# Who pays and who is paid

As someone about to put ADA into a checkpoint, or about to act on one, I want to see every payment of its life before I sign: where the money comes from, who receives it, how much it is and which transaction moves it. This page is that list, from the booking to the termination of a convicted identity.

```mermaid
flowchart LR
  Booker([Booker]) -->|booking| Request[Booked request]
  Request -->|fold| Checkpoint[Checkpoint]
  Request -->|return, from the deadline| Refund([Refund address])
  Checkpoint -->|advance: premium| Payee([Named payee])
  Claimant([Claimant]) -->|claim: stake| Checkpoint
  Checkpoint -->|settlement: freeze bond and stake| Claimant
  Checkpoint -->|conviction: checkpoint deposit| Convictor([Convictor])
  Checkpoint -->|conviction: freeze bond and pool| Refund
  Checkpoint -->|conviction| Pending[Pending termination]
  Pending -->|termination booking| Termination[Termination request]
  Termination -->|terminating fold| Treasury([Cardano treasury])
```

## The amounts

The diagram shows the main routes; the table below has all of them. These are the amounts of the release, which the table uses:

| Name | Amount |
|---|---|
| minimum ADA of a checkpoint output | 5 ADA |
| checkpoint deposit | 50 ADA |
| freeze bond | 5 ADA |
| premium of one rotation | 2 ADA |
| stake of a suspension claim | 22 ADA |
| treasury share of a refuted stake | 13.2 ADA |
| termination carrier | 1.5 ADA |
| deposit of a conviction commitment | 5 ADA |

Two amounts are chosen by whoever creates a registry: the registration cost and the minimum tip. The release and its test registries use a minimum tip of 1.5 ADA.

The **holding** of a request is everything the checkpoint will start with: the minimum ADA, the checkpoint deposit, the freeze bond and an initial pool of at least one premium. At the release's amounts it is at least 62 ADA. The **pool** is what remains of a checkpoint's ADA for paying premiums.

## Every payment

"Stays" in the recipient column means the money is held on chain and leaves only by a later row.

| Transaction | Source | Recipient | Amount | Read from |
|---|---|---|---|---|
| Booking | booker's wallet: the controller or a benefactor | stays in the booked request | holding, plus registration cost, plus minimum tip | `book_registration`; `booking_inversion`, `booking_refuses_inexact_contents`, `booking_refuses_pool_below_premium` |
| Fold | booked request | stays in the checkpoint | the holding: 5 + 50 + 5 ADA and the pool | `spend_registration`; `fold_delivers_committed` |
| Fold | booked request | Cardano treasury | registration cost | `money_routed`; `treasury_covers_registration_costs` |
| Fold | booked request | whoever submits the fold | the tip | `money_routed` asks nothing of the tip; `treasury_covers_registration_costs` |
| Return | booked request | refund address named in the request | holding plus registration cost: all but the tip | `money_routed`; `return_pays_refund_address` |
| Return | booked request | whoever submits the return | the tip | `money_routed`; `return_pays_refund_address` |
| Advance (rotation) | pool | payee named by the submitter | premium, 2 ADA; nothing when the pool holds less | `validate_advance`; `Step.rotateKeepPaid_iff`, `Step.rotateKeepUnpaid_iff` |
| Top-up | submitter's wallet: anyone | stays in the pool | at least 2 ADA, once between two rotations | `validate_top_up`; `Step.topUp_iff` |
| Freeze | checkpoint's freeze bond | payee named by the submitter | 5 ADA, only when the pool is below one premium | `validate_freeze`; `Step.freeze_iff` |
| Restored bond (rotation that deposits) | submitter's wallet, with a signature of the new keys | stays in the checkpoint | 5 ADA when frozen; nothing when not frozen | `validate_advance`; `Step.rotateDepositPaid_iff`, `deposit_step_moves_named_amount` |
| Claim of a suspension | claimant's wallet | stays in the checkpoint | stake, 22 ADA | `validate_suspend`; `suspend_iff` |
| Refutation | claim's stake | Cardano treasury | 13.2 ADA | `validate_advance`; `refute_iff`, `refuteEarlier_iff` |
| Refutation | claim's stake | refuter | the rest of the stake, 8.8 ADA, in one output with any premium | `validate_advance`; `refute_iff`, `refuteEarlier_iff` |
| Refutation | pool | refuter | premium, 2 ADA; nothing when the pool holds less | `validate_advance`; `refute_iff`, `refuteEarlier_iff` |
| Settlement | checkpoint's freeze bond and the claim's stake | claimant | 5 + 22 ADA | `validate_settle`; `settle_iff` |
| Lift of a suspension | submitter's wallet | stays in the checkpoint | freeze bond, 5 ADA | `validate_advance`; `lift_iff` |
| Lift of a suspension | pool | payee named by the submitter | premium, 2 ADA; nothing when the pool holds less | `validate_advance`; `lift_iff` |
| Opening a conviction commitment | opener's wallet; the payee it names signs | stays in the commitment | 5 ADA | `validate_commitment_open` |
| Conviction | commitment | the payee the commitment names | 5 ADA | `validate_commitment_reveal` |
| Conviction | checkpoint deposit | the payee the commitment names (the convictor) | 50 ADA | `validate_convict`; `Step.convict_iff` |
| Conviction | checkpoint's freeze bond and pool | refund address named at registration | the pool, plus 5 ADA unless the checkpoint is frozen or suspended | `validate_convict`; `Step.convict_iff` |
| Conviction while a claim is open | claim's stake | claimant | 22 ADA | `validate_convict`; `conviction_during_claim_returns_stake` |
| Conviction | checkpoint's minimum ADA | stays in the pending termination | 5 ADA | `validate_convict` |
| Sweep of an expired commitment | commitment | whoever signs the sweep | 5 ADA | `validate_commitment_sweep` |
| Termination booking | pending termination | stays in the termination request | carrier and minimum tip, 1.5 + 1.5 ADA | `book_termination`; `termination_booking_inversion` |
| Termination booking | pending termination | whoever books | the rest of the minimum ADA, 2 ADA at a tip of 1.5 ADA | `validate_release`, `book_termination`; `booking_premium_exact` |
| Terminating fold | termination request | Cardano treasury | carrier, 1.5 ADA | `money_routed`; `termination_fold_donates` |
| Terminating fold | termination request | whoever submits the fold | the tip | `money_routed` asks nothing of the tip; `termination_fold_donates` |

A declared poison moves no money. Network fees are not listed: each transaction's submitter pays its own.

## Where the rules are written

The names in the last column are functions of the Aiken validators under `onchain/` and theorems of the Lean model under `lean/`. The checks of a checkpoint spend (`validate_advance` to `validate_release`) are in `onchain/validators/checkpoint_register.ak`, those of a request and of a termination in `onchain/lib/cardano_keri/application/`, and those of a commitment in `onchain/lib/cardano_keri/bounty_commitment.ak`. `return_pays_refund_address` is the theorem of that name in `lean/CardanoKeri/ApplicationGoals.lean`. A payment to a named address is made by an output that names the input it repays; [how a payment arrives](../what-it-does.md#how-a-payment-arrives) says what each check counts.

- Booking, fold, return and termination: [the registry and its checkpoints](registry-as-mpfs.md)
- Rotation, freeze, top-up and conviction: [identity operations](../architecture/identity-ops.md)
- Claim, refutation, settlement and lift: [freshness of a checkpoint](checkpoint-freshness.md)
