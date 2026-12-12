# Checkpoint freshness: theorem, witness and mutant ledger

The model is `lean/CardanoKeri/Freshness/Machine.lean`, the theorems are in
`Goals.lean`, the stories in `Scenarios.lean` (library `CardanoKeriFreshness`,
`lake build CardanoKeriFreshness`). Rulings R1–R18 are quoted in
[the design page](../docs/design/checkpoint-freshness.md).

Status of every theorem: **STATED** (proof `sorry`). The mutant column names
the single change to `Machine.lean` expected to make the theorem false; the
campaign runs after the proofs. The witness column names the story whose trunk
reaches the theorem's antecedent (for an existential, the story that is the
witness).

## Theorems

| Theorem | Ruling | Kind | Witness | Mutant expected to falsify it |
|---|---|---|---|---|
| `held_reply_honest_or_forged` | R3, R10 | invariant | `honest-reply-names-the-rotation`, `one-compromised-witness`, `four-lagging-witnesses` | `forge` without the `witnessNotCompromised` guard; `query` reporting the whole log instead of what the witness receipted |
| `minted_attestation_witnessed` | R3 | invariant | `one-attestation-two-maximum-ages` | `mint` without the `unlistedWitness` guard |
| `mint_dates_bounded` | R3 | step | `one-attestation-two-maximum-ages` | `mint` without the `futureDated` guard |
| `fresh_spend_signer_was_current` | R1, R2, R5.1, R10 | invariant | `one-attestation-two-maximum-ages` (the accepted spend) | `fresh` without the `tooOld` guard; `mint` without the `duplicateWitness` guard |
| `kept_roster_lag_bounded` | R10 | invariant | `four-lagging-witnesses` | `acceptedBy` without the `underReceipted` guard |
| `joint_rotation_lag_bounded` | R10, R11, XIV | invariant | `hunter-advances-past-the-rotation` | `jointAt` counting receipts outside the previous roster |
| `lagging_witnesses_satisfy_a_low_minimum` | R10 | existential | `four-lagging-witnesses` | `query` reporting the whole log instead of what the witness receipted |
| `replaced_roster_satisfies_any_minimum` | R10 | existential | `rotation-replaces-the-roster` | `receive` also updating the witnesses of the previous roster |
| `leaked_key_spends_without_freshness` | R1, R2 | existential | `leaked-old-key-stale-checkpoint` | `fresh` refusing a consumer with no requirement |
| `unwilling_controller_never_spends` | R6 | invariant | `leaked-old-key-stale-checkpoint` | `canSign` for the controller without `willing` |
| `one_attestation_two_maximum_ages` | R3 | existential | `one-attestation-two-maximum-ages` | `fresh` without the `tooOld` guard |
| `spend_keeps_tokens` | R3 | step | `one-attestation-two-maximum-ages` | `spend` erasing the presented token |
| `consume_keeps_tokens` | R3 | step | `establishment-only-misses-the-revocation` | `consume` erasing the presented token |
| `spend_ignores_holder` | R3 | universal | `one-attestation-two-maximum-ages` | `fresh` requiring the token's holder to be the submitter |
| `consume_ignores_holder` | R3 | universal | `establishment-only-misses-the-revocation` | the same |
| `advance_moves_checkpoint` | R3, #718 | step | `hunter-advances-past-the-rotation` | `advance` without `s.checkpoint < to` |
| `mismatched_attestation_refused_by_spend` | R3 | universal | `advance-retires-the-attestation` | `namesState` not comparing `ee` |
| `mismatched_attestation_refused_by_consume` | R3 | universal | `public-witnesses-bound-the-drag` | the same |
| `attestation_stops_matching_after_advance` | R3 | existential | `advance-retires-the-attestation` | the same |
| `accepted_anchor_holds_on_a_prefix` | R6 | invariant | `stale-authority-starves-a-delegation` | `consume` without the `notAnchored` guard |
| `fresh_anchor_reads_the_log_within_age` | R5.2, R7 | invariant | `public-witnesses-bound-the-drag` (refusals), `establishment-only-misses-the-revocation` (acceptance under the other comparison) | `namesLatest` returning `true` |
| `fresh_anchor_never_misses_an_old_revocation` | R7 | invariant | as above | `Query.holds` ignoring revocations |
| `establishment_comparison_misses_a_revocation` | R7 | existential | `establishment-only-misses-the-revocation` | the establishment comparison also checking `namesLatest` |
| `stale_checkpoint_starves_a_later_delegation` | R6 | universal | `delegation-refused-before-the-advance` | `consume` without the `signedByLaterKeys` guard |
| `public_witnesses_let_a_hunter_advance` | R7, #718, XIV | universal | `stale-authority-starves-a-delegation` | `obtains` for a third party ignoring publicity |
| `public_witnesses_answer_a_hunter` | R7, R10 | universal | `honest-reply-names-the-rotation` | `query` refusing every third party |
| `private_witnesses_answer_no_third_party` | R7 | universal | `private-witnesses-unbounded-drag` | `query` without the `privateWitnesses` guard |
| `unwilling_controller_queries_nothing` | R7 | universal | `stale-authority-starves-a-delegation` (the controller's refused advance) | `acts` ignoring `willing` |
| `fresh_acceptance_needs_a_token` | R3, R7 | step | `private-witnesses-unbounded-drag` (`noAttestation`) | `fresh` without the `notMinted` guard |
| `private_witnesses_drag_without_bound` | R7 | existential | `private-witnesses-unbounded-drag` | `obtains` for a third party ignoring `served` |
| `willing_controller_attests_privately` | R4 | progress | `one-attestation-two-maximum-ages` | `query` by the controller requiring public witnesses |
| `current_roster_has_enough_up_to_date` | R4, R10 | invariant | `one-attestation-two-maximum-ages` | `receive` not updating the receipting witnesses |
| `no_spend_while_suspended` | R11 | universal | `rotation-replaces-the-roster-suspended` | `spend` without the `suspendedCheckpoint` guard |
| `no_anchor_while_suspended` | R11 | universal | `rotation-replaces-the-roster-suspended` | `consume` without the `suspendedCheckpoint` guard |
| `no_advance_while_suspended` | R11, R15 | universal | `healthy-checkpoint-suspended-without-a-refuter` | `advance` without the `suspendedCheckpoint` guard |
| `unfollowable_suspension_stays` | R11, R15 | invariant | `rotation-replaces-the-roster-suspended` | `lift` without the `notJointlyConfirmed` guard |
| `stake_held_while_claimed` | R18 | invariant | `rotation-replaces-the-roster-claimed` | `suspend` not recording the stake, or `refute` keeping it |
| `settlement_pays_the_freeze_bond` | R16, R17, R18 | step | `healthy-checkpoint-suspended-without-a-refuter` | `settle` paying the suspender the deposit, keeping `B` held, or keeping the stake |
| `lifting_follows_the_rotation` | R15 | universal | `healthy-checkpoint-lifted-after-settlement` | `lift` leaving the checkpoint where it was, or re-posting no bond |
| `no_spend_while_claimed` | R13 | universal | `claim-open-keys-refused` | `spend` without the `keysRetired` guard |
| `claim_ends_past_the_rotation_or_suspended` | R13 | invariant | `healthy-checkpoint-claim-refuted`, `healthy-checkpoint-suspended-without-a-refuter` | `refute` leaving the checkpoint where it was |
| `claim_needs_the_committed_rotation` | R11, R12 | step | `rotation-replaces-the-roster-claimed` | `suspend` without the `notCommittedKeys` guard |
| `suspension_only_by_settlement` | R12 | step | `rotation-replaces-the-roster-suspended` | `settle` without the `windowOpen` guard |
| `unfollowable_rotation_is_suspendable` | R12 | progress | `rotation-replaces-the-roster-suspended` | `settle` refusing every claim |
| `unfollowable_claim_stands` | R12 | invariant | `rotation-replaces-the-roster-claimed` | `refute` without the `notJointlyConfirmed` guard |
| `live_refuter_saves_a_followable_checkpoint` | R12 | universal | `healthy-checkpoint-claim-refuted` | `refute` without the `windowClosed` guard reversed (refusing inside the window) |
| `refuted_suspender_loses_the_bond` | R12 | step | `healthy-checkpoint-claim-refuted`, `healthy-checkpoint-claim-refuted-by-advance` | `advance` clearing a claim without slashing |
| `healthy_claim_refuted_and_slashed` | R12 | existential | `healthy-checkpoint-claim-refuted` | `slashOf` paying the suspender |
| `willing_controller_refutes` | R14, R4 | universal | `endpoint-down-controller-refutes` | `obtains` for the controller requiring public witnesses |
| `controller_refutes_when_the_endpoint_is_down` | R14 | existential | `endpoint-down-no-hunter-refutes`, `endpoint-down-controller-refutes` | `refute` refusing the controller |
| `unfollowable_rotation_ends_in_suspension` | R11, R12, XIV | existential | `rotation-replaces-the-roster`, `rotation-replaces-the-roster-suspended` | `advance` without the `notJointlyConfirmed` guard |
| `followable_checkpoint_suspended_without_a_refuter` | R12 | existential | `healthy-checkpoint-suspended-without-a-refuter` | `suspend` refusing a jointly confirmed rotation |
| `fresh_ok_iff`, `acceptedBy_ok_iff` and the eighteen action `*_ok_iff` | all | inversion | every story | removing any one guard of the action |

## Semantic atoms

| Atom | Class | Where | Theorems that bind it |
|---|---|---|---|
| a forged reply needs a compromised witness key | evidence | `forge` | `held_reply_honest_or_forged`, `fresh_spend_signer_was_current` |
| an honest reply reports what its witness receipted, dated now | evidence | `query`, `receive` | the same, `lagging_witnesses_satisfy_a_low_minimum` |
| an event needs `bt` distinct receipts of the accepting roster | evidence | `acceptedBy` | `kept_roster_lag_bounded`, `current_roster_has_enough_up_to_date` |
| the mint reads the checkpoint and attests only that it is right | evidence | `mint` | `minted_attestation_witnessed`, `mint_ok_iff` |
| replies from distinct witnesses of the checkpoint's list | evidence | `mint` | `minted_attestation_witnessed` |
| replies name the checkpoint's establishment event | evidence | `mint` | `minted_attestation_witnessed`, `fresh_spend_signer_was_current` |
| no reply dated after the mint's upper bound | evidence | `mint` | `mint_dates_bounded` |
| attested time is the oldest reply date | evidence | `mint` | `mint_dates_bounded`, `fresh_spend_signer_was_current` |
| minimum count and maximum age are the consumer's | authorization | `fresh` | `fresh_spend_signer_was_current`, `one_attestation_two_maximum_ages` |
| a consumer requiring none accepts at its risk | authorization | `fresh` | `leaked_key_spends_without_freshness` |
| the attestation names the checkpoint now | composition | `fresh` | `mismatched_attestation_refused_by_*`, `attestation_stops_matching_after_advance` |
| anchors compare the latest event | evidence | `consume` | `fresh_anchor_reads_the_log_within_age`, `establishment_comparison_misses_a_revocation` |
| use consumes nothing; holder irrelevant | effect | `spend`, `consume` | `*_keeps_tokens`, `*_ignores_holder` |
| events after a later establishment are not readable | refusal | `consume` | `stale_checkpoint_starves_a_later_delegation` |
| third parties need public witnesses or served events | authorization | `query`, `obtains` | `public_witnesses_*`, `private_witnesses_*` |
| an unwilling controller does nothing on Cardano | authorization | `acts`, `canSign` | `unwilling_controller_*` |
| advance only through jointly confirmed rotations | composition | `advance`, `jointAt` | `unfollowable_rotation_ends_in_suspension`, `joint_rotation_lag_bounded` |
| the committed next key's rotation backs a bonded claim; an unrefuted claim suspends; a suspended checkpoint is refused | terminality | `suspend`, `settle`, `spend`, `consume`, `advance` | `no_*_while_suspended`, `claim_needs_the_committed_rotation`, `suspension_only_by_settlement` |
| an open claim retires the checkpoint's keys | authorization | `spend` | `no_spend_while_claimed` |
| a refutation needs the outgoing quorum within the window, advances to the rotation and pays the bond to the refuter | value | `refute`, `advance`, `slashOf` | `live_refuter_saves_a_followable_checkpoint`, `refuted_suspender_loses_the_bond`, `unfollowable_claim_stands` |
| a settled suspension is lifted by the quorum receipts at the cost of re-posting the freeze bond | value | `lift` | `lifting_follows_the_rotation`, `unfollowable_suspension_stays` |

## Open

- The bond's size and the window's length are security parameters of the
  registry's creation (R14); their values are not ruled.
- The return of an unrefuted claim's own bond is not ruled.
- The suspension in `CardanoKeri.Checkpoint` (evidence variant, stake, window,
  refutation, settlement, lifting) is the following slice; the machine's doc
  declares the correspondence.
