# Checkpoint freshness: theorem, witness and mutant ledger

The model is `lean/CardanoKeri/Freshness/Machine.lean`, the theorems are in
`Goals.lean`, the stories in `Scenarios.lean` (library `CardanoKeriFreshness`,
`lake build CardanoKeriFreshness`). Rulings R1–R18 are quoted in
[the design page](../docs/design/checkpoint-freshness.md).

Status of every theorem: **STATED** (proof `sorry`). The mutant column names
one single-atom change to `Machine.lean` expected to make the theorem false:
the deletion of a guard (named by the refusal it raises), or, for an atom that
no guard carries, a change of effect. The campaign runs after the proofs. The
witness column names the story whose trunk reaches the theorem's antecedent
(for an existential, the story that is the witness). Every story replays at
build time (`#guard`).

## Guarantees

| Theorem | Ruling | Kind | Witness | Mutant expected to falsify it |
|---|---|---|---|---|
| `held_reply_honest_or_forged` | R3, R10 | invariant | `honest-reply-names-the-rotation`, `one-compromised-witness`, `four-lagging-witnesses` | `forge` without `witnessNotCompromised`; effect: `query` reporting the whole log instead of what the witness receipted |
| `minted_attestation_witnessed` | R3, R9 | invariant | `one-attestation-two-maximum-ages`, `forged-roster-refused` (refusal) | `mint` without `unlistedWitness`; `mint` without the roster and threshold comparison of `notCheckpointState` |
| `mint_dates_bounded` | R3 | step | `one-attestation-two-maximum-ages` | `mint` without `futureDated` |
| `fresh_spend_signer_was_current` | R1, R2, R5.1, R10, R11, XIV | invariant | `one-attestation-two-maximum-ages`, `four-lagging-witnesses` | `fresh` without `tooOld`; `mint` without `duplicateWitness`; effect: `outgoingQuorum` one smaller |
| `joint_rotation_lag_bounded` | R10, R11, XIV | invariant | `hunter-advances-past-the-rotation` | effect: `jointBy` counting receipts outside the previous roster |
| `lagging_witnesses_satisfy_a_low_minimum` | R10 | existential | `four-lagging-witnesses` | effect: `query` reporting the whole log |
| `replaced_roster_satisfies_any_minimum` | R10, R11 | existential | `rotation-replaces-the-roster` | effect: `append` also crediting the outgoing roster with receipts |
| `leaked_key_spends_without_freshness` | R1, R2 | existential | `leaked-old-key-stale-checkpoint` | `fresh` refusing a consumer with no requirement |
| `unwilling_controller_never_spends` | R6 | invariant | `leaked-old-key-stale-checkpoint` | `canSign` for the controller without `willing` |
| `one_attestation_two_maximum_ages` | R3 | existential | `one-attestation-two-maximum-ages` | `fresh` without `tooOld` |
| `spend_keeps_tokens` | R3 | step | `one-attestation-two-maximum-ages` | effect: `spend` erasing the presented token |
| `consume_keeps_tokens` | R3 | step | `establishment-only-misses-the-revocation` | effect: `consume` erasing the presented token |
| `spend_ignores_holder` | R3 | universal | `one-attestation-two-maximum-ages` | `fresh` requiring the token's holder to be the submitter |
| `consume_ignores_holder` | R3 | universal | `establishment-only-misses-the-revocation` | the same |
| `advance_moves_checkpoint` | R3, #718 | step | `hunter-advances-past-the-rotation` | `advance` without the order clause of `notLaterEstablishment` |
| `mismatched_attestation_refused_by_spend` | R3 | universal | `advance-retires-the-attestation` | `namesState` not comparing `ee` |
| `mismatched_attestation_refused_by_consume` | R3 | universal | `public-witnesses-bound-the-drag` | the same |
| `attestation_stops_matching_after_advance` | R3, R9 | existential | `advance-retires-the-attestation` | the same |
| `accepted_anchor_holds_on_a_prefix` | R6 | invariant | `stale-authority-starves-a-delegation` | `consume` without `notAnchored` |
| `fresh_anchor_reads_the_log_within_age` | R5.2, R7, R10 | invariant | `public-witnesses-bound-the-drag` | `namesLatest` returning `true` |
| `fresh_anchor_never_misses_an_old_revocation` | R7 | invariant | `public-witnesses-bound-the-drag` | effect: `Query.holds` ignoring revocations |
| `establishment_comparison_misses_a_revocation` | R7 | existential | `establishment-only-misses-the-revocation` | the establishment comparison also checking `namesLatest` |
| `stale_checkpoint_starves_a_later_delegation` | R6 | universal | `delegation-refused-before-the-advance` | `consume` without `signedByLaterKeys` |
| `public_witnesses_let_a_hunter_advance` | R7, #718, XIV | universal | `stale-authority-starves-a-delegation`, `handover-with-both-quorums` | `obtains` for a third party ignoring publicity |
| `public_witnesses_answer_a_hunter` | R7, R10 | universal | `honest-reply-names-the-rotation` | `query` refusing every third party |
| `private_witnesses_answer_no_third_party` | R7 | universal | `private-witnesses-unbounded-drag` | `query` without `privateWitnesses` |
| `unwilling_controller_queries_nothing` | R7 | universal | `delegation-refused-before-the-advance` | `acts` ignoring `willing` |
| `fresh_acceptance_needs_a_token` | R3, R7 | step | `private-witnesses-unbounded-drag` | `fresh` without `notMinted` |
| `private_witnesses_drag_without_bound` | R7 | existential | `private-witnesses-unbounded-drag` | `obtains` for a third party ignoring `served`; effect: `setPublic` not recording the change in `publicity` |
| `willing_controller_attests_privately` | R4 | progress | `one-attestation-two-maximum-ages` | `query` by the controller requiring public witnesses |
| `current_roster_has_enough_up_to_date` | R4, R10 | invariant | `one-attestation-two-maximum-ages` | effect: `receive` not updating the receipting witnesses |

## The suspension

| Theorem | Ruling | Kind | Witness | Mutant expected to falsify it |
|---|---|---|---|---|
| `no_spend_while_suspended` | R11, R16 | universal | `rotation-replaces-the-roster-suspended` | `spend` without `suspendedCheckpoint` |
| `no_anchor_while_suspended` | R11, R16 | universal | `rotation-replaces-the-roster-suspended` | `consume` without `suspendedCheckpoint` |
| `no_advance_while_suspended` | R15 | universal | `healthy-checkpoint-suspended-without-a-refuter` | `advance` without `suspendedCheckpoint` |
| `suspension_lifted_only_by_quorum_receipts` | R15, XIV | step | `late-receipts-lift-the-suspension`, `healthy-checkpoint-lifted-after-settlement` | `lift` without `notJointlyConfirmed` |
| `late_receipts_lift_a_suspension` | R15, XIV | existential | `late-receipts-lift-the-suspension` | `receipt` refusing receipts from the outgoing roster |
| `stake_held_while_claimed` | R18 | invariant | `rotation-replaces-the-roster-claimed` | effect: `suspend` not recording the stake, or `refute` keeping it |
| `settlement_pays_the_freeze_bond` | R16, R17, R18 | step | `healthy-checkpoint-suspended-without-a-refuter` | `settle` without `windowOpen`; effect: paying the deposit, or keeping `B` or the stake |
| `settlement_enabled` | R12 | universal | `healthy-checkpoint-suspended-without-a-refuter` | `settle` refusing every claim |
| `lifting_follows_the_rotation` | R15, R17 | universal | `healthy-checkpoint-lifted-after-settlement` | effect: `lift` leaving the checkpoint where it was, or re-posting no bond |
| `no_spend_while_claimed` | R13 | universal | `claim-open-keys-refused` | `spend` without `keysRetired` |
| `claim_ends_past_the_rotation_or_suspended` | R13 | invariant | `healthy-checkpoint-claim-refuted`, `healthy-checkpoint-suspended-without-a-refuter` | effect: `refute` leaving the checkpoint where it was |
| `claim_needs_the_committed_rotation` | R11, R12, R18 | step | `rotation-replaces-the-roster-claimed` | `suspend` without `notCommittedKeys` |
| `suspension_only_by_settlement` | R12 | step | `rotation-replaces-the-roster-suspended` | `settle` without `windowOpen` |
| `unfollowable_rotation_is_suspendable` | R12 | progress | `rotation-replaces-the-roster-suspended` | `settle` refusing every claim |
| `committed_unfollowable_claim_settles` | R12 | progress | `rotation-replaces-the-roster-suspended` | `settle` refusing every claim |
| `unfollowable_claim_stands` | R12 | invariant | `rotation-replaces-the-roster-claimed` | `refute` without `notJointlyConfirmed` |
| `refuter_saves_a_followable_checkpoint` | R12, R15 | universal | `healthy-checkpoint-claim-refuted`, `late-refutation-before-settlement` | a window deadline on `refute` |
| `refutation_names_the_claim` | R12, R15 | step | `healthy-checkpoint-claim-refuted` | `refute` without `notClaimedRotation` |
| `refuted_claimant_loses_its_stake` | R12, R14 | step | `healthy-checkpoint-claim-refuted` | effect: `slashOf` paying the claimant |
| `refuted_suspender_loses_the_bond` | R12 | step | `healthy-checkpoint-claim-refuted`, `healthy-checkpoint-claim-refuted-by-advance` | effect: `advance` clearing a claim without slashing |
| `willing_controller_refutes` | R14, R4 | universal | `endpoint-down-controller-refutes` | `obtains` for the controller requiring public witnesses |
| `controller_refutes_when_the_endpoint_is_down` | R14 | existential | `endpoint-down-no-hunter-refutes`, `endpoint-down-controller-refutes` | `refute` refusing the controller |
| `unfollowable_rotation_ends_in_suspension` | R11, R12, XIV | existential | `rotation-replaces-the-roster`, `rotation-replaces-the-roster-suspended` | `advance` without `notJointlyConfirmed` |
| `healthy_claim_refuted_and_slashed` | R12 | existential | `healthy-checkpoint-claim-refuted` | effect: `slashOf` paying the suspender |
| `followable_checkpoint_suspended_without_a_refuter` | R12 | existential | `healthy-checkpoint-suspended-without-a-refuter` | `suspend` refusing a jointly confirmed rotation |

## Inversions and refusals

Each `*_ok_iff` gives the guards and the exact effect of one action; each
`*_refusals` binds every guard, in the order the machine checks it, to its
named refusal. The mutant for an `*_ok_iff` is the deletion of any one guard of
that action, or any change of its effect; for a `*_refusals` it is the swap of
the named refusal of that guard, or the reordering of two guards.

| Action or check | Success | Refusals, in order |
|---|---|---|
| `fresh` | `fresh_ok_iff` | `fresh_refusals`: `noAttestation`, `notMinted`, `notCheckpointState` (no state, then mismatch), `notLatestEvent`, `tooFewWitnesses`, `tooOld` |
| `acceptedBy` | `acceptedBy_ok_iff` | `acceptedBy_refusals`: `unlistedReceipt`, `duplicateReceipt`, `underReceipted` |
| `rotationAcceptedBy` | `rotationAcceptedBy_ok_iff` | `rotationAcceptedBy_refusals`: `unlistedReceipt`, `duplicateReceipt`, `underReceipted` |
| `tick` | `tick_ok_iff` | `tick_never_refused` (effect mutant: time not advancing) |
| `rotate` | `rotate_ok_iff` | `rotate_refusals`: `notPreRotated`, `saidReused`, then `rotationAcceptedBy` |
| `interact` | `interact_ok_iff` | `interact_refusals`: `notPreRotated`, `saidReused`, then `acceptedBy` |
| `receipt` | `receipt_ok_iff` | `receipt_refusals`: `eventNotInLog`, `unlistedReceipt`, `duplicateReceipt` |
| `serve` | `serve_ok_iff` | `serve_refusals`: `servedBeyondLog` |
| `setPublic` | `setPublic_ok_iff` | `setPublic_never_refused` (effect mutant: the change not logged) |
| `leak` | `leak_ok_iff` | `leak_refusals`: `keyNotInLog` |
| `compromise` | `compromise_ok_iff` | `compromise_never_refused` (effect mutant: the witness not recorded) |
| `query` | `query_ok_iff` | `query_refusals`: `unwillingController`, `privateWitnesses`, `witnessHasNoLog` |
| `forge` | `forge_ok_iff` | `forge_refusals`: `witnessNotCompromised` |
| `advance` | `advance_ok_iff` | `advance_refusals`: `unwillingController`, `suspendedCheckpoint`, `notLaterEstablishment`, `notJointlyConfirmed`, `withheld` |
| `suspend` | `suspend_ok_iff` | `suspend_refusals`: `unwillingController`, `suspendedCheckpoint`, `claimOpen`, `notFollowingRotation` (not the next, then no checkpoint state), `notCommittedKeys`, `withheld` |
| `refute` | `refute_ok_iff` | `refute_refusals`: `unwillingController`, `noClaim`, `notClaimedRotation`, `notJointlyConfirmed`, `withheld` |
| `settle` | `settle_ok_iff` | `settle_refusals`: `unwillingController`, `noClaim`, `windowOpen` |
| `lift` | `lift_ok_iff` | `lift_refusals`: `unwillingController`, `notSuspended` (not suspended, then no settled rotation), `notJointlyConfirmed`, `withheld` |
| `mint` | `mint_ok_iff` | `mint_refusals`: `unwillingController`, `expiredValidity`, `noReplies`, `replyNotHeld`, `duplicateWitness`, `notCheckpointState`, `unlistedWitness`, `disagreeingReplies`, `notCheckpointState`, `futureDated` |
| `burn` | `burn_ok_iff` | `burn_refusals`: `unwillingController`, `noToken` |
| `spend` | `spend_ok_iff` | `spend_refusals`: `suspendedCheckpoint`, `keysRetired`, `expiredValidity`, `cannotSign`, `notCheckpointKey`, then `fresh` |
| `consume` | `consume_ok_iff` | `consume_refusals`: `unwillingController`, `suspendedCheckpoint`, `expiredValidity`, `beyondLog`, `beforeCheckpoint`, `signedByLaterKeys`, `withheld`, `notAnchored`, then `fresh` |

## Semantic atoms

| Atom | Class | Where | Theorems that bind it |
|---|---|---|---|
| a forged reply needs a compromised witness key | evidence | `forge` | `held_reply_honest_or_forged`, `fresh_spend_signer_was_current` |
| an honest reply reports what its witness receipted, dated now | evidence | `query`, `receive` | the same, `lagging_witnesses_satisfy_a_low_minimum` |
| receipts carry their instant and may arrive late | evidence | `append`, `receipt` | `held_reply_honest_or_forged`, `late_receipts_lift_a_suspension`, `joint_rotation_lag_bounded` |
| an event needs `bt` distinct receipts of its roster; a rotation also admits outgoing receipts | evidence | `acceptedBy`, `rotationAcceptedBy` | `current_roster_has_enough_up_to_date`, `rotationAcceptedBy_ok_iff` |
| enrollment: a nonempty roster, a positive threshold, positive stake and window | evidence | `Reach.initial`, `enrolled` | every reachable-state theorem |
| replies from distinct witnesses of the checkpoint's list | evidence | `mint` | `minted_attestation_witnessed` |
| the mint attests only that the checkpoint is right, roster and threshold included | evidence | `mint` | `minted_attestation_witnessed`, `mint_ok_iff` |
| no reply dated after the mint's upper bound; attested time is the oldest | evidence | `mint` | `mint_dates_bounded`, `fresh_spend_signer_was_current` |
| minimum count and maximum age are the consumer's | authorization | `fresh` | `fresh_spend_signer_was_current`, `one_attestation_two_maximum_ages` |
| a consumer requiring none accepts at its risk | authorization | `fresh` | `leaked_key_spends_without_freshness` |
| the attestation names the checkpoint now | composition | `fresh` | `mismatched_attestation_refused_by_*`, `attestation_stops_matching_after_advance` |
| anchors compare the latest event | evidence | `consume` | `fresh_anchor_reads_the_log_within_age`, `establishment_comparison_misses_a_revocation` |
| use consumes nothing; holder irrelevant | effect | `spend`, `consume` | `*_keeps_tokens`, `*_ignores_holder` |
| events after a later establishment are not readable | refusal | `consume` | `stale_checkpoint_starves_a_later_delegation` |
| third parties need public witnesses or served events; publicity is logged | authorization | `query`, `obtains`, `setPublic` | `public_witnesses_*`, `private_witnesses_*`, `willing_controller_attests_privately` |
| an unwilling controller does nothing on Cardano | authorization | `acts`, `canSign` | `unwilling_controller_*` |
| advance only through jointly confirmed rotations | composition | `advance`, `jointAt` | `unfollowable_rotation_ends_in_suspension`, `public_witnesses_let_a_hunter_advance` |
| an open claim retires the checkpoint's keys | authorization | `spend` | `no_spend_while_claimed` |
| the committed next key's rotation backs a staked claim; only an unrefuted claim suspends | terminality | `suspend`, `settle` | `claim_needs_the_committed_rotation`, `suspension_only_by_settlement` |
| refutation until settlement, naming the claim, pays the stake to the refuter | value | `refute`, `advance`, `slashOf` | `refuter_saves_a_followable_checkpoint`, `refutation_names_the_claim`, `refuted_claimant_loses_its_stake` |
| settlement pays `B` and returns the stake | value | `settle` | `settlement_pays_the_freeze_bond` |
| late quorum receipts lift a suspension, re-posting `B` | value | `lift`, `receipt` | `lifting_follows_the_rotation`, `late_receipts_lift_a_suspension` |

## Open

- The values of the suspension's stake and window are security parameters of
  the registry's creation (R14); they are not ruled.
- That someone submits a settlement once a window has elapsed is an external
  premise (`EXTERNAL-PREMISES.md`); the model states that it is enabled.
- The suspension in `CardanoKeri.Checkpoint` (evidence variant, stake, window,
  refutation, settlement, lifting) is the following slice; the machine's doc
  declares the correspondence.
