# Who pays and who is paid

As someone about to put ADA into a checkpoint, or about to act on one, I want to see every payment of its life before I sign: where the money comes from, who receives it, how much it is and which transaction moves it. This page is that list, from the booking to the termination of a convicted identity.

```mermaid
flowchart LR
  Booker([Booker]) -->|booking| Request[Booked request]
  Request -->|fold| Checkpoint[Checkpoint]
  Request -->|return, from the deadline| Refund([Refund address])
  Checkpoint -->|advance: premium| Payee([Payee output])
  Claimant([Claimant]) -->|claim: stake| Checkpoint
  Checkpoint -->|settlement: freeze bond and stake| Claimant
  Checkpoint -->|conviction: checkpoint deposit| Convictor([Convictor])
  Checkpoint -->|conviction: freeze bond and pool| Refund
  Checkpoint -->|conviction| Convicted[Convicted checkpoint]
  Convicted -->|termination booking| Termination[Termination request]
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

Two amounts are chosen by whoever creates a registry, so they differ from one registry to the next: the registration cost and the minimum tip. The [user guide](../user/registry-journey.md#deploy) and the registries recorded on preprod use a minimum tip of 0.5 ADA. Where a figure below depends on the tip, the table gives the rule and then the figure at 0.5 ADA.

The **holding** of a request is everything the checkpoint will start with: the minimum ADA, the checkpoint deposit, the freeze bond and an initial pool of at least one premium. At the release's amounts it is at least 62 ADA. The **pool** is what remains of a checkpoint's ADA for paying premiums.

## Every payment

The **recipient** is what a validator enforces. Where no validator names one, the row says the money may be kept by whoever submits the transaction, and what else may become of it. "Stays" means the money is held on chain and leaves only by a later row.

The **output** column says what the validator asks of the output that receives the money. A *repayment datum* is an inline datum naming the spent input the payment repays: the checkpoint or the request. A commitment's deposit goes back in an output with *no datum*: with a repayment datum attached, the transaction is refused.

| Transaction | Source | Recipient | Amount | Output | Read from |
|---|---|---|---|---|---|
| Booking | booker's wallet: the controller or a benefactor | stays in the booked request | holding, plus registration cost, plus minimum tip, exactly | the request's datum | `book_registration`; `booking_inversion`, `booking_refuses_inexact_contents`, `booking_refuses_pool_below_premium` |
| Fold | booked request | stays in the checkpoint | the holding, exactly: 5 + 50 + 5 ADA and the pool | the checkpoint's initial datum | `spend_registration`; `fold_delivers_committed` |
| Fold | booked request | Cardano treasury | at least the registration cost | the transaction's donation field | `money_routed`; `treasury_covers_registration_costs` |
| Fold | booked request | may be kept by whoever submits; may also be donated to the treasury or paid to anyone | the tip | nothing asked | `money_routed`; `treasury_covers_registration_costs` |
| Return | booked request | refund address named in the request | at least holding plus registration cost: all but the minimum tip | repayment datum | `money_routed`; `return_pays_refund_address` |
| Return | booked request | may be kept by whoever submits; may also be paid to the refund address or to anyone | what the refund leaves, at most the minimum tip | nothing asked | `money_routed`; `return_pays_refund_address` |
| Advance (rotation) | pool | may be kept by whoever submits; may be paid to any address | at least the premium, 2 ADA; nothing when the pool holds less | repayment datum | `validate_advance`; `Step.rotateKeepPaid_iff`, `Step.rotateKeepUnpaid_iff` |
| Top-up | submitter's wallet: anyone | stays in the pool | at least 2 ADA, once between two rotations | the checkpoint's datum | `validate_top_up`; `Step.topUp_iff` |
| Freeze | checkpoint's freeze bond | may be kept by whoever submits; may be paid to any address | at least 5 ADA, only when the pool is below one premium | repayment datum | `validate_freeze`; `Step.freeze_iff` |
| Restored bond (rotation that deposits) | submitter's wallet, with a signature of the new keys | stays in the checkpoint | 5 ADA when frozen; nothing when not frozen | the checkpoint's datum | `validate_advance`; `Step.rotateDepositPaid_iff`, `deposit_step_moves_named_amount` |
| Claim of a suspension | claimant's wallet | stays in the checkpoint | stake, 22 ADA, exactly | the checkpoint's datum with the claim | `validate_suspend`; `suspend_iff` |
| Refutation | claim's stake | Cardano treasury | 13.2 ADA, exactly | the transaction's donation field | `validate_advance`; `refute_iff` |
| Refutation | claim's stake and the pool | may be kept by whoever submits; may be paid to any address | at least the rest of the stake, 8.8 ADA, plus the premium when the pool holds it, in one output | repayment datum | `validate_advance`; `refute_iff` |
| Settlement | checkpoint's freeze bond and the claim's stake | claimant's address recorded in the claim | at least 5 + 22 ADA | repayment datum | `validate_settle`; `settle_iff` |
| Lift of a suspension | submitter's wallet | stays in the checkpoint | freeze bond, 5 ADA | the checkpoint's datum | `validate_advance`; `lift_iff` |
| Lift of a suspension | pool | may be kept by whoever submits; may be paid to any address | at least the premium, 2 ADA; nothing when the pool holds less | repayment datum | `validate_advance`; `lift_iff` |
| Opening a conviction commitment | opener's wallet; the payee it names signs | stays in the commitment | 5 ADA, exactly | the commitment's datum | `validate_commitment_open`; `OpenEvent` |
| Reveal without a conviction, inside the commitment's window | commitment | the payee the commitment names, who signs; an address with no stake part | 5 ADA, exactly | no datum | `validate_commitment_reveal`; `RevealEventAt` |
| Conviction | commitment | the payee the commitment names, who signs; an address with no stake part | 5 ADA, exactly | no datum | `validate_commitment_reveal` |
| Conviction | checkpoint deposit | the payee the commitment names (the convictor); an address with no stake part | 50 ADA, exactly | repayment datum | `validate_convict`; `Step.convict_iff` |
| Conviction | checkpoint's freeze bond and pool | refund address named at registration | at least the pool, plus 5 ADA unless the checkpoint is frozen or suspended | repayment datum | `validate_convict`; `Step.convict_iff` |
| Conviction while a claim is open | claim's stake | claimant's address recorded in the claim | at least 22 ADA | repayment datum | `validate_convict`; `conviction_during_claim_returns_stake` |
| Conviction | checkpoint's minimum ADA | stays in the convicted checkpoint | 5 ADA, exactly | the convicted datum | `validate_convict` |
| Sweep of an expired commitment | commitment | the key the sweep names, which signs it: anyone's; an address with no stake part | 5 ADA, exactly | no datum | `validate_commitment_sweep`; `SweepEventAt` |
| Termination booking | convicted checkpoint | stays in the termination request | carrier plus minimum tip, exactly: 1.5 ADA + tip (2 ADA at a tip of 0.5 ADA) | no datum | `book_termination`; `termination_booking_inversion` |
| Termination booking | convicted checkpoint | may be kept by whoever books; may be paid to anyone | minimum ADA less carrier and tip: 5 − 1.5 − tip (3 ADA at a tip of 0.5 ADA) | nothing asked | `validate_release`, `book_termination`; `booking_premium_exact` |
| Terminating fold | termination request | Cardano treasury | at least the request less the minimum tip: the carrier, 1.5 ADA | the transaction's donation field | `money_routed`; `termination_fold_donates` |
| Terminating fold | termination request | may be kept by whoever submits; may also be donated to the treasury or paid to anyone | the tip | nothing asked | `money_routed`; `termination_fold_donates` |

A claim on a checkpoint is refuted by any confirmed rotation the checkpoint can follow, whatever its number: `refute_iff` is that rule, and a registry deployed from contracts that carry #997 enforces it. A registry deployed from the contracts of releases 0.10.0 to 0.15.0 is narrower: only the claimed rotation, or one whose number is above the checkpoint's own and below the claimed one. The amounts and the treasury donation of a refutation are the same under both, as the two rows say; the contracts of releases 0.10.0 to 0.12.0 do not ask for the repayment datum. [The claim as the checkpoint enforces it](checkpoint-freshness.md#the-claim-as-the-checkpoint-enforces-it) gives both rules.

A declared poison moves no money. Network fees are not listed: each transaction's submitter pays its own.

## Where the rules are written

The names in the last column are functions of the Aiken validators under `onchain/`, and theorems or definitions of the Lean model under `lean/`. The checks of a checkpoint spend (`validate_advance` to `validate_release`) are in `onchain/validators/checkpoint_register.ak`, those of a request and of a termination in `onchain/lib/cardano_keri/application/`, and those of a commitment in `onchain/lib/cardano_keri/bounty_commitment.ak`. `return_pays_refund_address` is the theorem of that name in `lean/CardanoKeri/ApplicationGoals.lean`. The model states the commitment's events and leaves the amount of its deposit to the validator. [How a payment arrives](../what-it-does.md#how-a-payment-arrives) says what each check of a repayment datum counts.

- Booking, fold, return and termination: [the registry and its checkpoints](registry-as-mpfs.md)
- Rotation, freeze, top-up and conviction: [identity operations](../architecture/identity-ops.md)
- Claim, refutation, settlement and lift: [freshness of a checkpoint](checkpoint-freshness.md)
