# Checkpoint freshness: theorem, witness and mutant ledger

The model is `lean/CardanoKeri/Freshness/Machine.lean`, the theorems are in
`Goals.lean`, the stories in `Scenarios.lean` (library `CardanoKeriFreshness`,
`lake build CardanoKeriFreshness`). Rulings R1–R8 are quoted in
[the design page](../docs/design/checkpoint-freshness.md).

Status of every theorem: **STATED** (proof `sorry`). The mutant column names
the single change to `Machine.lean` expected to make the theorem false; the
campaign runs after the proofs. The witness column names the story whose trunk
reaches the theorem's antecedent (for an existential, the story that is the
witness).

## Theorems

| Theorem | Ruling | Kind | Witness | Mutant expected to falsify it |
|---|---|---|---|---|
| `held_reply_honest_or_forged` | R3, premise | invariant | `honest-reply-names-the-rotation`, `one-compromised-witness` | `forge` without the `witnessNotCompromised` guard |
| `minted_attestation_witnessed` | R3 | invariant | `one-attestation-two-maximum-ages` | `mint` without the `unlistedWitness` guard |
| `mint_dates_bounded` | R3 | step | `one-attestation-two-maximum-ages` | `mint` without the `futureDated` guard |
| `fresh_spend_signer_was_current` | R1, R2, R5.1 | invariant | `one-attestation-two-maximum-ages` (the accepted spend) | `fresh` without the `tooOld` guard |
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
| `public_witnesses_let_a_hunter_advance` | R7, #718 | universal | `stale-authority-starves-a-delegation` | `obtains` for a third party ignoring publicity |
| `public_witnesses_answer_a_hunter` | R7 | universal | `honest-reply-names-the-rotation` | `query` refusing every third party |
| `private_witnesses_answer_no_third_party` | R7 | universal | `private-witnesses-unbounded-drag` | `query` without the `privateWitnesses` guard |
| `unwilling_controller_queries_nothing` | R7 | universal | `stale-authority-starves-a-delegation` (the controller's refused advance) | `acts` ignoring `willing` |
| `fresh_acceptance_needs_a_token` | R3, R7 | step | `private-witnesses-unbounded-drag` (`noAttestation`) | `fresh` without the `notMinted` guard |
| `private_witnesses_drag_without_bound` | R7 | existential | `private-witnesses-unbounded-drag` | `obtains` for a third party ignoring `served` |
| `willing_controller_attests_privately` | R4 | progress | `one-attestation-two-maximum-ages` | `query` by the controller requiring public witnesses |
| `fresh_ok_iff` and the fourteen `*_ok_iff` | all | inversion | every story | removing any one guard of the action |

## Semantic atoms

| Atom | Class | Where | Theorems that bind it |
|---|---|---|---|
| a forged reply needs a compromised witness key | evidence | `forge` | `held_reply_honest_or_forged`, `fresh_spend_signer_was_current` |
| an honest reply reports the log and the time | evidence | `query` | the same |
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

## Open

- A witness that is honest but has not seen an establishment event is
  not represented (see the premise in `EXTERNAL-PREMISES.md`).
