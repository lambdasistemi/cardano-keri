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

All 27 public theorems below are **PROVED** with standard axioms only. The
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

The [machine](CardanoKeri/Checkpoint.lean) names the role and
transaction for each evidence read. Its executable law is `stepFn`, with
`replay` for ordered histories. The [statements](CardanoKeri/CheckpointSuspensionGoals.lean)
give the inputs, action and expected result of each property. Read each
`Inv` row in both directions. The three base rows partition every base spend
by source. The other four action rows range over all sources.
The last inversion covers nonempty replay. An empty trace returns its input.

| Theorem in CardanoKeri.Checkpoint.Suspension | Ruling and observation | Reachable probe | Change expected to falsify the statement |
|---|---|---|---|
| `Inv.ordinary_iff` | R17, preserve all ordinary steps and their value | ordinary | ordinary |
| `Inv.suspend_iff` | R11–R18, exact evidence, available B, locked stake | open, oldPosition, notFollowing, uncommitted, unsigned | position, following, commitment, signature, reservation, stake-in |
| `Inv.claimed_base_iff` | R12, R17, R18, advance through the event and split the stake, maintain the claim or convict and return the stake | advanceRefutes, wrongAdvance, maintenance, reserved, advanceClock, topUpAmount, convictedWhileClaimed | advance-target, slash, topup, clock, amount, conviction-drops-stake, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `Inv.refute_iff` | R12, R15, named rotation, premium, donation and the rest of the stake | wrongRefutation, forgedSuspensionNeverSettles, emptyPool, refuteClock | refute-event, slash, clock, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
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
| `advance_refutes` | R12, exact first rotation, donation and the rest to the rotator | advanceRefutes, wrongAdvance, advanceClock | slash, advance-target, clock, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `refuted_claim_never_settles` | R19, neither resolution path permits the old settlement | noReopen, advanceRefutes, forgedSuspensionNeverSettles | retain-claim |
| `settlement_enabled` | R12, R14, unrefuted at maturity even with receipts available | maturity | late |
| `suspension_only_by_settlement` | R19, an actual mature settlement in the history | maturity, maintenance | early |
| `late_receipts_lift` | R15, R17, install the rotation and replace B | lateLift | lift-bond |
| `consumers_iff` | R13, R16, separate reads before, during and after a claim | keys | keys, anchors |
| `value_conserved` | R17, R18, held plus funded equals successor plus paid | balance | stake-in, stake-return, bond-paid, lift-bond, double-refund, conviction-drops-stake, split-loses-value |
| `suspension_is_not_conviction` | R16, R17, live tip, refund address and deposit preserved | open | refund, forfeit-returns-to-claimant |
| `conviction_during_claim_returns_stake` | 2026-12-16, the ordinary conviction plus the claim's stake to the suspender | convictedWhileClaimed, convictionInstance | conviction-drops-stake, conviction-pays-convictor, conviction-refused |
| `claim_never_shields_duplicity` | 2026-12-16, a conviction accepted without a claim is accepted with it | convictionInstance | conviction-refused |
| `stake_never_lost_silently` | 2026-12-16, every exit of a claim accounts for the whole stake | convictedWhileClaimed, forgedSuspensionNeverSettles, maturity | conviction-drops-stake, slash, stake-return, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `refuted_stake_split` | 2026-12-16, a positive treasury amount and the rest of the stake to the refuter | selfRefutation, advanceRefutes, forgedSuspensionNeverSettles | slash, refutation-pays-whole-stake, forfeit-returns-to-claimant, split-loses-value |
| `self_refutation_costs` | 2026-12-16, the claimant's whole receipt is the no-claim receipt plus the stake less the treasury amount | selfRefutation | refutation-pays-whole-stake, forfeit-returns-to-claimant |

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
lake env lean --run checkpoint-suspension-mutants/Probes.lean
lake env bash checkpoint-suspension-mutants/run.sh
lake env lean --run checkpoint-suspension-mutants/Driver.lean --examples > /tmp/suspension.jsonl
head -1 /tmp/suspension.jsonl | lake env lean --run checkpoint-suspension-mutants/Driver.lean
```

[mutants.tsv](checkpoint-suspension-mutants/mutants.tsv) lists one literal
edit per row and every probe required to turn false. The finite fault set
covers source and time guards, evidence and event identity, transfer amounts
and destinations, persistence, consumer refusal and composition with the
base steps. The runner elaborates a disposable copy with the same checks,
omitting only their aggregate guard. It requires a green baseline, one
replacement, a successful run, the same nonempty probe inventory and every
named failure. A changed example is evidence about that input only. These
controls make no claim of exhaustive faults or proof sensitivity.

The JSON probe accepts one finite evidence table and ordered list of actions
using the example parameters. It emits each input, action, flow, resulting
state, balances and both consumption decisions. A refused spend ends the
trace with a null result. Empty histories, malformed input and decreasing
time fail the driver. The examples exercise the local
machine only. They do not execute the application mint, fold, a validator or a wallet.

[Recorded run](checkpoint-suspension-mutants/results.txt) with Lean 4.27.0.
All 32 baseline probes held. Each of the 37 changes made every probe named
in its row fail. The hosted Lean job runs the runner after the build. The
first five lines bind the run to its source files.
