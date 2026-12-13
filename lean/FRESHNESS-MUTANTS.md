# Checkpoint freshness: theorem, witness and mutant ledger

The model is `lean/CardanoKeri/Freshness/Machine.lean`, the theorems are in
`Goals.lean`, the stories in `Scenarios.lean` (library `CardanoKeriFreshness`,
`lake build CardanoKeriFreshness`). Rulings R1–R19 are quoted in
[the design page](../docs/design/checkpoint-freshness.md).

Status of every theorem: **PROVED** (`#print axioms` on a clean build: at most
`propext`, `Quot.sound` and `Classical.choice`). The mutant column names
single changes of `Machine.lean` from `freshness-mutants/mutants.tsv`. Each is
run by `freshness-mutants/run.sh`: it compiles the mutated machine and
evaluates `freshness-mutants/Probes.lean`, a concrete trace and a decidable
check of the theorem's statement per probe. On the model every probe holds;
under each mutant the probes it names turn false, a concrete counterexample to
the theorems that cite it. For an existential statement the cited mutant removes the
capability the statement exhibits for every trace, and the row says which:
losing one witness trace is not a counterexample to an existential. `freshness-mutants/results.txt` records the run:
the machine's digest, the model run and, per mutant, `KILLED` with the probes
that turned false. A total action (`tick`, `setPublic`, `compromise`) has one
mutant that introduces a refusal (falsifying its `*_never_refused`) and one
that changes its effect (falsifying its `*_ok_iff`). The witness column names
the story whose trunk reaches the theorem's antecedent; every story replays at
build time (`#guard`).

## Guarantees

| Theorem | Ruling | Kind | Witness | Mutants that falsify it (`freshness-mutants/mutants.tsv`) |
|---|---|---|---|---|
| `held_reply_honest_or_forged` | R3, R10 | invariant | `honest-reply-names-the-rotation`, `one-compromised-witness`, `four-lagging-witnesses` | `forge-any`, `query-whole-log` |
| `minted_attestation_witnessed` | R3, R9 | invariant | `one-attestation-two-maximum-ages`, `forged-roster-refused` (refusal) | `mint-unlisted`, `mint-roster`, `mint-threshold`, `mint-dup` |
| `mint_dates_bounded` | R3 | step | `one-attestation-two-maximum-ages` | `mint-future` |
| `fresh_spend_signer_was_current` | R1, R2, R5.1, R10, R11, XIV | invariant | `one-attestation-two-maximum-ages`, `four-lagging-witnesses` | `fresh-too-old`, `mint-dup` |
| `joint_rotation_lag_bounded` | R10, R11, XIV | invariant | `hunter-advances-past-the-rotation` | `joint-by-untimed` |
| `lagging_witnesses_satisfy_a_low_minimum` | R10 | existential | `four-lagging-witnesses` | `spend-requires-current` (every accepted spend is then by a current key) |
| `replaced_roster_satisfies_any_minimum` | R10, R11 | existential | `rotation-replaces-the-roster` | `spend-requires-current` (every accepted spend is then by a current key) |
| `leaked_key_spends_without_freshness` | R1, R2 | existential | `leaked-old-key-stale-checkpoint` | `fresh-lenient-refuses` (no consumer accepts without an attestation) |
| `unwilling_controller_never_spends` | R6 | invariant | `leaked-old-key-stale-checkpoint` | `sign-unwilling` |
| `one_attestation_two_maximum_ages` | R3 | existential | `one-attestation-two-maximum-ages` | `fresh-too-old` (no spend is then refused as too old) |
| `spend_keeps_tokens` | R3 | step | `one-attestation-two-maximum-ages` | `spend-erases` |
| `consume_keeps_tokens` | R3 | step | `establishment-only-misses-the-revocation` | `consume-erases` |
| `spend_ignores_holder` | R3 | universal | `one-attestation-two-maximum-ages` | `fresh-holder` |
| `consume_ignores_holder` | R3 | universal | `establishment-only-misses-the-revocation` | `fresh-holder` |
| `advance_moves_checkpoint` | R3, #718 | step | `hunter-advances-past-the-rotation` | `advance-order` |
| `mismatched_attestation_refused_by_spend` | R3 | universal | `advance-retires-the-attestation` | `names-ee` |
| `mismatched_attestation_refused_by_consume` | R3 | universal | `public-witnesses-bound-the-drag` | `names-ee` |
| `attestation_stops_matching_after_advance` | R3, R9 | existential | `advance-retires-the-attestation` | `spend-refuses-tokens` (no spend presenting a token is then accepted) |
| `accepted_anchor_holds_on_a_prefix` | R6 | invariant | `stale-authority-starves-a-delegation` | `consume-not-anchored` |
| `fresh_anchor_reads_the_log_within_age` | R5.2, R7, R10 | invariant | `public-witnesses-bound-the-drag` | `latest-true` |
| `fresh_anchor_never_misses_an_old_revocation` | R7 | invariant | `public-witnesses-bound-the-drag` | `holds-ignores-revoke` |
| `establishment_comparison_misses_a_revocation` | R7 | existential | `establishment-only-misses-the-revocation` | `establishment-checks-latest` (the establishment comparison then reads the latest event) |
| `stale_checkpoint_starves_a_later_delegation` | R6 | universal | `delegation-refused-before-the-advance` | `consume-later-keys` |
| `public_witnesses_let_a_hunter_advance` | R7, #718, XIV | universal | `stale-authority-starves-a-delegation`, `handover-with-both-quorums` | `obtains-ignores-public` |
| `public_witnesses_answer_a_hunter` | R7, R10 | universal | `honest-reply-names-the-rotation` | `query-refuses-third` |
| `private_witnesses_answer_no_third_party` | R7 | universal | `private-witnesses-unbounded-drag` | `query-ignores-privacy` |
| `unwilling_controller_queries_nothing` | R7 | universal | `delegation-refused-before-the-advance` | `acts-ignores-willing` |
| `fresh_acceptance_needs_a_token` | R3, R7 | step | `private-witnesses-unbounded-drag` | `fresh-not-minted` |
| `private_witnesses_drag_without_bound` | R7 | existential | `private-witnesses-unbounded-drag` | `obtains-ignores-served` (with private witnesses a third party then reads nothing) |
| `willing_controller_attests_privately` | R4 | progress | `one-attestation-two-maximum-ages`, `mint-counts-only-held-replies` | `query-controller-needs-public` |
| `current_roster_has_enough_up_to_date` | R4, R10 | invariant | `one-attestation-two-maximum-ages` | `append-no-seen` |

## The suspension

| Theorem | Ruling | Kind | Witness | Mutants that falsify it (`freshness-mutants/mutants.tsv`) |
|---|---|---|---|---|
| `no_spend_while_suspended` | R11, R16 | universal | `rotation-replaces-the-roster-suspended` | `spend-ignores-suspension` |
| `no_anchor_while_suspended` | R11, R16 | universal | `rotation-replaces-the-roster-suspended` | `consume-ignores-suspension` |
| `no_advance_while_suspended` | R15 | universal | `healthy-checkpoint-suspended-without-a-refuter` | `advance-ignores-suspension` |
| `suspension_lifted_only_by_quorum_receipts` | R15, XIV | step | `late-receipts-lift-the-suspension`, `healthy-checkpoint-lifted-after-settlement` | `lift-ignores-joint` |
| `late_receipts_lift_a_suspension` | R15, XIV | existential | `late-receipts-lift-the-suspension` | `lift-refuses` (no suspension is then ever lifted) |
| `stake_held_while_claimed` | R18 | invariant | `rotation-replaces-the-roster-claimed` | `suspend-no-stake` |
| `settlement_pays_the_freeze_bond` | R16, R17, R18 | step | `healthy-checkpoint-suspended-without-a-refuter` | `settle-stake-only` |
| `settlement_enabled` | R12 | universal | `healthy-checkpoint-suspended-without-a-refuter` | `settle-refuses` |
| `lifting_follows_the_rotation` | R15, R17 | universal | `healthy-checkpoint-lifted-after-settlement` | `lift-no-repost` |
| `no_spend_while_claimed` | R13 | universal | `claim-open-keys-refused` | `spend-ignores-claim` |
| `claim_ends_past_the_rotation_or_suspended` | R13 | invariant | `healthy-checkpoint-claim-refuted`, `healthy-checkpoint-suspended-without-a-refuter` | `refute-stays` |
| `claim_needs_the_committed_rotation` | R11, R12, R18 | step | `rotation-replaces-the-roster-claimed` | `suspend-ignores-committed` |
| `open_claim_names_the_committed_rotation` | R19 | invariant | `rotation-replaces-the-roster-claimed` | `suspend-ignores-next` |
| `refuted_claim_never_settles` | R19 | invariant | `forged-suspension-never-settles` | `refute-keeps-claim` |
| `advanced_claim_never_settles` | R19, A-003 | invariant | `healthy-checkpoint-claim-refuted-by-advance` | `advance-keeps-claim` |
| `suspension_only_by_settlement` | R12 | step | `rotation-replaces-the-roster-suspended` | `settle-ignores-window` |
| `unfollowable_rotation_is_suspendable` | R12 | progress | `rotation-replaces-the-roster-suspended` | `settle-refuses` |
| `committed_unfollowable_claim_settles` | R12 | progress | `rotation-replaces-the-roster-suspended` | `settle-refuses` |
| `unfollowable_claim_stands` | R12 | invariant | `rotation-replaces-the-roster-claimed` | `refute-ignores-joint` |
| `refuter_saves_a_followable_checkpoint` | R12, R15 | universal | `healthy-checkpoint-claim-refuted`, `late-refutation-before-settlement` | `refute-deadline` |
| `refutation_names_the_claim` | R12, R15 | step | `healthy-checkpoint-claim-refuted` | `refute-ignores-name` |
| `refuted_claimant_loses_its_stake` | R12, R14 | step | `healthy-checkpoint-claim-refuted` | `slash-to-claimant` |
| `refuted_suspender_loses_the_bond` | R12 | step | `healthy-checkpoint-claim-refuted`, `healthy-checkpoint-claim-refuted-by-advance` | `advance-no-slash` |
| `willing_controller_refutes` | R14, R4 | universal | `endpoint-down-controller-refutes` | `obtains-controller-needs-public` |
| `controller_refutes_when_the_endpoint_is_down` | R14 | existential | `endpoint-down-no-hunter-refutes`, `endpoint-down-controller-refutes` | `obtains-controller-needs-public` (the controller then cannot refute with private witnesses) |
| `unfollowable_rotation_ends_in_suspension` | R11, R12, XIV | existential | `rotation-replaces-the-roster`, `rotation-replaces-the-roster-suspended` | `advance-ignores-joint` (no advance is then refused for want of joint confirmation) |
| `healthy_claim_refuted_and_slashed` | R12 | existential | `healthy-checkpoint-claim-refuted` | `slash-to-claimant` (the stake then goes back to the claimant) |
| `followable_checkpoint_suspended_without_a_refuter` | R12 | existential | `healthy-checkpoint-suspended-without-a-refuter` | `settle-refuses-joint` (a claim on a jointly confirmed rotation then never settles; receipts persist) |

## Inversions and refusals

Each `*_ok_iff` gives the guards and the exact effect of one action; each
`*_refusals` binds every guard, in the order the machine checks it, to its
named refusal. The last column names the mutants of `mutants.tsv`, each
killed in `results.txt` by a probe on that action. A refusal swapped for
another name falsifies the `*_refusals` and leaves success unchanged; a guard
deleted or an effect changed in the action itself (not in a helper both sides
of the equivalence share) falsifies the `*_ok_iff`.

| Action or check | Success | Refusals, in order | Mutants that falsify them |
|---|---|---|---|
| `fresh` | `fresh_ok_iff` | `fresh_refusals`: `noAttestation`, `notMinted`, `notCheckpointState` (no state, then mismatch), `notLatestEvent`, `tooFewWitnesses`, `tooOld` | `fresh-too-old`, `fresh-not-minted`, `names-ee`, `latest-true`, `no-attestation-swapped` |
| `acceptedBy` | `acceptedBy_ok_iff` | `acceptedBy_refusals`: `unlistedReceipt`, `duplicateReceipt`, `underReceipted` | `unlisted-swapped`, `accepted-ignores-threshold` |
| `rotationAcceptedBy` | `rotationAcceptedBy_ok_iff` | `rotationAcceptedBy_refusals`: `unlistedReceipt`, `duplicateReceipt`, `underReceipted` | `under-swapped`, `rotation-ignores-threshold` |
| `tick` | `tick_ok_iff` | `tick_never_refused` (effect mutant: time not advancing) | `tick-refuses`, `tick-stuck` |
| `rotate` | `rotate_ok_iff` | `rotate_refusals`: `notPreRotated`, `saidReused`, then `rotationAcceptedBy` | `said-swapped`, `under-swapped`, `append-ignores-said`, `rotation-ignores-threshold` |
| `interact` | `interact_ok_iff` | `interact_refusals`: `notPreRotated`, `saidReused`, then `acceptedBy` | `append-ignores-said` (an edit inside `acceptedBy`, such as `accepted-ignores-threshold`, reaches `interact` unchanged and binds only the `acceptedBy` row) |
| `receipt` | `receipt_ok_iff` | `receipt_refusals`: `eventNotInLog`, `unlistedReceipt`, `duplicateReceipt` | `dup-receipt-swapped`, `receipt-new-roster-only`, `receipt-ignores-duplicate` |
| `serve` | `serve_ok_iff` | `serve_refusals`: `servedBeyondLog` | `serve-swapped`, `serve-ignores-bound` |
| `setPublic` | `setPublic_ok_iff` | `setPublic_never_refused` (effect mutant: the change not logged) | `set-public-refuses`, `set-public-stuck`, `publicity-unlogged` |
| `leak` | `leak_ok_iff` | `leak_refusals`: `keyNotInLog` | `leak-swapped`, `leak-any` |
| `compromise` | `compromise_ok_iff` | `compromise_never_refused` (effect mutant: the witness not recorded) | `compromise-refuses`, `compromise-unrecorded` |
| `query` | `query_ok_iff` | `query_refusals`: `unwillingController`, `privateWitnesses`, `witnessHasNoLog` | `query-ignores-privacy`, `acts-ignores-willing`, `query-whole-log`, `query-private-swapped` |
| `forge` | `forge_ok_iff` | `forge_refusals`: `witnessNotCompromised` | `forge-any`, `forge-swapped` |
| `advance` | `advance_ok_iff` | `advance_refusals`: `unwillingController`, `suspendedCheckpoint`, `notLaterEstablishment`, `notJointlyConfirmed`, `withheld` | `advance-order`, `advance-ignores-suspension`, `advance-ignores-joint`, `advance-no-slash`, `advance-joint-swapped` |
| `suspend` | `suspend_ok_iff` | `suspend_refusals`: `unwillingController`, `suspendedCheckpoint`, `claimOpen`, `notFollowingRotation` (not the next, then no checkpoint state), `notCommittedKeys`, `withheld` | `suspend-ignores-next`, `suspend-ignores-committed`, `suspend-refuses-joint`, `suspend-no-stake`, `suspend-claim-swapped` |
| `refute` | `refute_ok_iff` | `refute_refusals`: `unwillingController`, `noClaim`, `notClaimedRotation`, `notJointlyConfirmed`, `withheld` | `refute-ignores-name`, `refute-ignores-joint`, `refute-stays`, `refute-keeps-claim`, `refute-deadline`, `refute-name-swapped` |
| `settle` | `settle_ok_iff` | `settle_refusals`: `unwillingController`, `noClaim`, `windowOpen` | `settle-ignores-window`, `settle-stake-only`, `settle-refuses`, `settle-window-swapped`, `settle-refuses-joint` |
| `lift` | `lift_ok_iff` | `lift_refusals`: `unwillingController`, `notSuspended` (not suspended, then no settled rotation), `notJointlyConfirmed`, `withheld` | `lift-swapped`, `lift-ignores-joint`, `lift-no-repost`, `lift-refuses` |
| `mint` | `mint_ok_iff` | `mint_refusals`: `unwillingController`, `expiredValidity`, `noReplies`, `replyNotHeld`, `duplicateWitness`, `notCheckpointState`, `unlistedWitness`, `disagreeingReplies`, `notCheckpointState`, `futureDated` | `mint-unlisted`, `mint-roster`, `mint-threshold`, `mint-future`, `mint-dup`, `mint-future-swapped`, `mint-ignores-held` |
| `burn` | `burn_ok_iff` | `burn_refusals`: `unwillingController`, `noToken` | `burn-swapped`, `burn-any` |
| `spend` | `spend_ok_iff` | `spend_refusals`: `suspendedCheckpoint`, `keysRetired`, `expiredValidity`, `cannotSign`, `notCheckpointKey`, then `fresh` | `spend-ignores-suspension`, `spend-ignores-claim`, `sign-unwilling`, `spend-erases`, `spend-claim-swapped`, `spend-requires-current`, `spend-refuses-tokens` |
| `consume` | `consume_ok_iff` | `consume_refusals`: `unwillingController`, `suspendedCheckpoint`, `expiredValidity`, `beyondLog`, `beforeCheckpoint`, `signedByLaterKeys`, `withheld`, `notAnchored`, then `fresh` | `consume-ignores-suspension`, `consume-not-anchored`, `consume-later-keys`, `consume-erases`, `consume-later-swapped` |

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
