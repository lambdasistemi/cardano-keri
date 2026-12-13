# Checkpoint suspension statements and witnesses

[The suspension rulings](../docs/design/checkpoint-freshness.md) R11–R19
apply to one checkpoint under principle XIV. The base is
`CardanoKeri.Checkpoint` at `93508750df93a1b8069c3eb62ce5f88fc7e2c50b`.
All 22 public theorems below are **PROVED**. Their statements are unchanged
from `7aae4b617ab8750d16dc7fda19fa1625223cbfb6`. The axiom inventory
checks the public results and their private proof helpers. These are local
checkpoint guarantees. Implementation correspondence remains open. The model excludes duplicity
conviction while a stake is pending. The separate conviction after settlement
uses the original Step with zero freeze bond left to refund.

## Reading the examples

In [Scenarios.lean](CardanoKeri/CheckpointSuspension/Scenarios.lean), every
spend starts from an ordered prefix replayed from absence. Registration at
slot 0 locks deposit 100, freeze bond 5 and pool 2. A claim at 2 locks 11 more.
At 5 settlement first becomes possible. The claimant at address 4 gets 16
if nobody refutes. If address 2 presents the receipts first it gets 11 and
the funded premium of 2. With the pool empty it still gets 11. Address 3
can lift at 9 when late receipts arrive by posting 5. All amounts and times
are examples. R14 fixes no production values. The untrusted input checks are
finite interpretations of cryptographic premises, not signature tests.

The [machine](CardanoKeri/CheckpointSuspension.lean) names the role and
transaction for each evidence read. Its executable law is `stepFn`, with
`replay` for ordered histories. The [statements](CardanoKeri/CheckpointSuspension/Goals.lean)
give the inputs, action and expected result of each property. Read each
`Inv` row in both directions. The three base rows partition every in-scope
base spend by source. The other four action rows range over all sources.
The last inversion covers nonempty replay. An empty trace returns its input.

| Theorem in CardanoKeri.CheckpointSuspension | Ruling and observation | Reachable probe | Change expected to falsify the statement |
|---|---|---|---|
| `Inv.ordinary_iff` | R17, preserve all ordinary steps and their value | ordinary | ordinary |
| `Inv.suspend_iff` | R11–R18, exact evidence, available B, locked stake | open, oldPosition, notFollowing, uncommitted, unsigned | position, following, commitment, signature, reservation, stake-in |
| `Inv.claimed_base_iff` | R12, R17, R18, advance through the event or maintain the claim | advanceRefutes, wrongAdvance, maintenance, reserved, advanceClock, topUpAmount | advance-target, slash, topup, clock, amount |
| `Inv.refute_iff` | R12, R15, named rotation, premium and stake | wrongRefutation, forgedSuspensionNeverSettles, emptyPool, refuteClock | refute-event, slash, clock |
| `Inv.settle_iff` | R16–R19, maturity, exact payee and bonds | maturity | early, late, payee, stake-return, bond-paid |
| `Inv.suspended_base_iff` | R15–R17, preserve suspension or convict separately | maintenance, reserved, duplicity | poison, double-refund |
| `Inv.lift_iff` | R15, R17, same event, new B, advance | wrongLift, lateLift, emptyPool | lift-event, lift-bond |
| `Inv.replay_cons_iff` | Ordered checkpoint spends including equal slots | ordered | time |
| `jointBy_iff` | XIV, transaction mint and dated evidence over the same event | confirmed | receipt-identity |
| `jointBy_monotone` | R15, usable at 9 and still usable at 10 | confirmed | receipt-time |
| `open_claim_backed` | R11, R18, R19, authenticated rotation and both bonds | stake, unsigned | signature, stake-held |
| `suspended_backed` | R16–R19, authentic event and only D plus pool left | settledValue | bond-held |
| `stake_iff_claim` | R18, only open claims hold the fixed stake | stake, settledValue | stake-held |
| `refuter_wins` | R12, R19, no expiry before settlement | forgedSuspensionNeverSettles, lateRefutation | slash |
| `advance_refutes` | R12, exact first rotation and payment to rotator | advanceRefutes, wrongAdvance, advanceClock | slash, advance-target, clock |
| `refuted_claim_never_settles` | R19, neither resolution path permits the old settlement | noReopen, advanceRefutes, forgedSuspensionNeverSettles | retain-claim |
| `settlement_enabled` | R12, R14, unrefuted at maturity even with receipts available | maturity | late |
| `suspension_only_by_settlement` | R19, an actual mature settlement in the history | maturity, maintenance | early |
| `late_receipts_lift` | R15, R17, install the rotation and replace B | lateLift | lift-bond |
| `consumers_iff` | R13, R16, separate reads before, during and after a claim | keys | keys, anchors |
| `value_conserved` | R17, R18, held plus funded equals successor plus paid | balance | stake-in, stake-return, bond-paid, lift-bond, double-refund |
| `suspension_is_not_conviction` | R16, R17, live tip, refund address and deposit preserved | open | refund |

The clock change removes the slot check from the first rotation after a claim.
With receipts arriving at 9, both refutation and advance must refuse at 8 and
pay at 9. The amount change rounds a top-up of 1 up to the minimum of 2.
The checkpoint must refuse 1 and accept exactly 2, raising its pool from 2 to 4.

## Executable controls

Run from `lean/` in the Lean shell.

```sh
lake build CardanoKeriCheckpointSuspension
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
trace with a null result. Empty histories, malformed input, decreasing time
and out-of-scope spends fail the driver. The examples exercise the local
machine only. They do not execute the application mint, fold, a validator or a wallet.

[Recorded run](checkpoint-suspension-mutants/results.txt) with Lean 4.27.0.
All 29 baseline probes held. Each of the 31 changes made every probe named
in its row fail. The first five lines bind the run to its source files.
