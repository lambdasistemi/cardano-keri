# Checkpoint suspension statements and witnesses

[The suspension rulings](../docs/design/checkpoint-freshness.md) R11–R19
apply to one checkpoint under principle XIV. The suspended machine is the
checkpoint machine the validator implements: the namespace
`CardanoKeri.Checkpoint.Suspension` in `CardanoKeri/Checkpoint.lean` wraps the
base machine of the same module and leaves its definitions unchanged.
The model includes a duplicity conviction submitted while a claim is open:
it returns the claim's stake to the suspender, ends the claim and runs the
ordinary conviction of the same checkpoint. A refuted claim pays the refuter
the treasury amount of the stake to the registry's treasury, which is
Singular's `World.treasury`, fed by a transaction's ledger donation, and the
rest of the stake to the refuter. The amount is fixed at creation and not
decided here. After settlement the conviction
uses the original Step with zero freeze bond left to refund. These are local
checkpoint guarantees. Implementation correspondence remains open.

A claim is checked as a script can check it: the rotation is later than the
tip, its keys open the installed next commitment and it is signed. Until the
claim settles, every jointly confirmed rotation the checkpoint would accept
with no claim refutes it, whatever its sequence number.

All public theorems below are **PROVED** with standard axioms only. The
axiom inventory checks them and their private proof helpers.

## Reading the examples

In [CheckpointSuspensionScenarios.lean](CardanoKeri/CheckpointSuspensionScenarios.lean), every
spend starts from an ordered prefix replayed from absence. Registration at
slot 0 locks deposit 100, freeze bond 5 and pool 2. A claim at 2 locks 11 more.
At 5 settlement first becomes possible. The claimant at address 4 gets 16
if nobody refutes. The treasury amount is 7. If address 2 presents the receipts
first, 7 go to the treasury and it gets the other 4 and the funded premium of 2.
With the pool empty it still gets 4. A claimant refuting its own claim gets back
the same 4 and loses the 7. Address 3
can lift at 9 when late receipts arrive by posting 5. All amounts and times
are examples. R14 fixes no production values. The untrusted input checks are
finite interpretations of cryptographic premises, not signature tests.

A second set of stories has reused next keys: the rotation at 4 opens the
commitment the tip made, so the claim on it opens while the rotation at 2 has
its receipts. The rotation at 2 refutes it. The claim on the rotation at 4 can
then be made again from the checkpoint at 2, with a new stake.
[CheckpointSuspensionWitnesses.lean](CardanoKeri/CheckpointSuspensionWitnesses.lean)
states these as theorems, with one witness per guard of the refutation,
a fork under a colluding quorum, and the claim that settled before the rotation
at 2 was used. A third set has a stolen next key: the claim on a forged
rotation, at a lower number or the same one, answered by the confirmed rotation,
and the claims on a forged rotation that nobody answers or nobody can answer,
which suspend for good while that rotation has no joint confirmation and the
checkpoint is not convicted.

The [machine](CardanoKeri/Checkpoint.lean) names the role and
transaction for each evidence read. Its executable law is `stepFn`, with
`replay` for ordered histories. The [statements](CardanoKeri/CheckpointSuspensionGoals.lean)
give the inputs, action and expected result of each property. Read each
`Inv` row in both directions. The three base rows partition every base spend
by source. The other four action rows range over all sources.
The last inversion covers nonempty replay. An empty trace returns its input.

| Theorem in CardanoKeri.Checkpoint.Suspension | Ruling and observation | Reachable probe | Change expected to falsify the statement |
|---|---|---|---|
| `Inv.base_iff` | R17, preserve all base steps and their value | base | base |
| `Inv.suspend_iff` | R11–R18, exact evidence, available B, locked stake, no reading of the log | open, oldPosition, followingUnread, uncommitted, unsigned | position, following, commitment, signature, reservation, stake-in |
| `confirmed_rotation_refutes` | no expiry before settlement, whatever the sequence number | reusedKeysRefutation | the ledger of [earlier-refutation-mutants](earlier-refutation-mutants/mutants.tsv) |
| `refute_refuses_at_or_below_the_checkpoint` | a refutation is later than the checkpoint, with no upper bound | reusedKeysRefused | none of its own |
| `single_log_refuses_refutation_at_another_number` | with one log and no key committed twice, only the claimed number refutes | reusedKeysRefused | none of its own |
| `single_log_refuses_advance_to_another_number` | the same for an advance, when joint evidence exists only for rotations that open the commitment | wrongAdvance | none of its own |
| `advance_read_is_joint` | a passing advance read has a jointly confirmed rotation at that number | confirmed | none of its own |
| `refutation_is_an_ordinary_advance` | it moves the checkpoint no further than an advance | reusedKeysRefutation | none of its own |
| `claimed_advance_iff_ordinary` | a claim changes nothing about an advance except who gets the stake | anyNumberAdvance, advanceRefutes | advance-claimed-number-only, advance-over-a-claim-refused |
| `refutation_needs_joint_receipts` | without receipts it refutes nothing | reusedKeysRefused | digest-dropped, receipt-time-dropped |
| `follows_is_never_read` | no guard reads which rotation belongs to the log | followingUnread | following |
| `suspension_from_base_needs_a_new_claim` | a later suspension needs a new claim and a settlement | reusedKeysRefutation | none of its own |
| the four `duplicity` statements | two rotations at different sequence numbers are no duplicity | the witness `r2_is_no_rival` | none of its own |
| `Inv.claimed_base_iff` | R12, R17, R18, advance through the event and split the stake, maintain the claim or convict and return the stake | advanceRefutes, anyNumberAdvance, maintenance, reserved, advanceClock, topUpAmount, convictedWhileClaimed | advance-claimed-number-only, advance-over-a-claim-refused, slash, topup, clock, amount, conviction-drops-stake, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `Inv.refute_iff` | R12, R15, any confirmed rotation later than the tip, premium, donation and the rest of the stake | wrongRefutation, forgedSuspensionNeverSettles, emptyPool, refuteClock | slash, clock, refute-claimed-event-only, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `Inv.settle_iff` | R16–R19, maturity, exact payee and bonds | maturity | early, late, payee, stake-return, bond-paid |
| `Inv.suspended_base_iff` | R15–R17, preserve suspension or convict separately | maintenance, reserved, duplicity | poison, double-refund |
| `Inv.lift_iff` | R15, R17, same event, new B, advance | wrongLift, lateLift, emptyPool | lift-event, lift-bond |
| `Inv.replay_cons_iff` | Ordered checkpoint spends including equal slots | ordered | time |
| `jointBy_iff` | XIV, transaction mint and dated evidence over the same event | confirmed | receipt-identity |
| `jointBy_monotone` | R15, usable at 9 and still usable at 10 | confirmed | receipt-time |
| `open_claim_backed` | R11, R18, R19, authenticated rotation and both bonds | stake, unsigned | signature, stake-held |
| `suspended_backed` | R16–R19, authentic event and only D plus pool left | settledValue | bond-held |
| `stake_iff_claim` | R18, only open claims hold the fixed stake | stake, settledValue | stake-held |
| `refuter_wins` | R12, R19, no expiry before settlement | forgedSuspensionNeverSettles, lateRefutation | slash, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `advance_refutes` | R12, an advance to any number, donation and the rest to the rotator | advanceRefutes, anyNumberAdvance, wrongAdvance, advanceClock | slash, advance-claimed-number-only, advance-over-a-claim-refused, clock, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `refuted_claim_never_settles` | R19, no refutation or advance at the claimed number or past it permits the old settlement | noReopen, advanceRefutes, forgedSuspensionNeverSettles | retain-claim |
| `settlement_enabled` | R12, R14, unrefuted at maturity even with receipts available | maturity | late |
| `suspension_only_by_settlement` | R19, an actual mature settlement in the history | maturity, maintenance | early |
| `late_receipts_lift` | R15, R17, install the rotation and replace B | lateLift | lift-bond |
| `unconfirmed_suspension_is_permanent` | issue 997, without receipts over the settled rotation no history without a conviction leaves the suspension | wrongLift, lateLift | lift-event |
| `consumers_iff` | R13, R16, separate reads before, during and after a claim | keys | keys, anchors |
| `value_conserved` | R17, R18, held plus funded equals successor plus paid | balance | stake-in, stake-return, bond-paid, lift-bond, double-refund, conviction-drops-stake, split-loses-value |
| `suspension_is_not_conviction` | R16, R17, live tip, refund address and deposit preserved | open | refund, forfeit-returns-to-claimant |
| `conviction_during_claim_returns_stake` | 2026-12-16, the ordinary conviction plus the claim's stake to the suspender | convictedWhileClaimed, convictionInstance | conviction-drops-stake, conviction-pays-convictor, conviction-refused |
| `claim_never_shields_duplicity` | 2026-12-16, a conviction accepted without a claim is accepted with it | convictionInstance | conviction-refused |
| `stake_never_lost_silently` | 2026-12-16, every exit of a claim accounts for the whole stake | convictedWhileClaimed, forgedSuspensionNeverSettles, maturity | conviction-drops-stake, slash, stake-return, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `refuted_stake_split` | 2026-12-16, a positive treasury amount and the rest of the stake to the refuter | selfRefutation, advanceRefutes, forgedSuspensionNeverSettles | slash, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `self_refutation_costs` | 2026-12-16, the claimant's whole receipt is the no-claim receipt plus the stake less the treasury amount | selfRefutation, reusedKeysSelfRefutation | refutation-pays-whole-stake, forfeit-returns-to-claimant |

The clock change removes the slot check from the first rotation after a claim.
With receipts arriving at 9, both refutation and advance must refuse at 8 and
pay at 9. The selfRefutation probe evaluates the equations of
`self_refutation_costs` on both refutation paths. forfeit-returns-to-claimant
pays the claimant 13 where the same rotation with no claim pays 2 and the
rest of the stake is 4, so it contradicts that statement. split-loses-value leaves the
claimant's receipt unchanged and does not. The amount change rounds a top-up of 1 up to the minimum of 2.
The checkpoint must refuse 1 and accept exactly 2, raising its pool from 2 to 4.

## Executable controls

Run from `lean/` in the Lean shell.

```sh
lake build
lake env lean checkpoint-suspension-mutants/Probes.lean
lake env bash checkpoint-suspension-mutants/run.sh
lake env bash earlier-refutation-mutants/run.sh
lake env lean --run checkpoint-suspension-mutants/Driver.lean --examples > /tmp/suspension.jsonl
head -1 /tmp/suspension.jsonl | lake env lean --run checkpoint-suspension-mutants/Driver.lean
```

[mutants.tsv](checkpoint-suspension-mutants/mutants.tsv) lists one literal
edit per row, the theorem that must stop elaborating and every probe required
to turn false. The finite fault set covers source and time guards, evidence and
event identity, transfer amounts and destinations, persistence, consumer
refusal and composition with the base steps. The faults of the refutation,
[earlier-refutation-mutants/mutants.tsv](earlier-refutation-mutants/mutants.tsv), run under the
same [runner](checkpoint-suspension-mutants/run.sh): a refutation kept to the
claimed rotation, to its number, to that number or a lower one, or to a strictly
lower one; an advance over a claim kept to that number or a lower one; a lift by
any confirmed rotation, or by one at the settled number or a lower one; and each
guard and payment of the refutation dropped.
The runner elaborates a disposable copy of the machine, theorems, stories and
witnesses, omitting only the aggregate story guard. It requires a green
baseline, one replacement, the same nonempty probe inventory, every named probe
false and the named theorem among the failed declarations. A changed example is
evidence about that input only. These controls make no claim of exhaustive
faults or proof sensitivity.

The JSON probe accepts one finite evidence table and ordered list of actions
using the example parameters. It emits each input, action, flow, resulting
state, balances and both consumption decisions. A refused spend ends the
trace with a null result. Empty histories, malformed input and decreasing
time fail the driver. The examples exercise the local
machine only. They do not execute the application mint, fold, a validator or a wallet.

[Recorded run](checkpoint-suspension-mutants/results.txt) with Lean 4.27.0, of
the machine in which only the claimed rotation or an earlier one refuted. The
hosted Lean job runs both ledgers on the present machine after the build.
