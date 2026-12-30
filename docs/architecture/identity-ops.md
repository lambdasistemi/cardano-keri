# Identity operations

```mermaid
sequenceDiagram
    participant A as Controller
    participant R as Current registry
    participant F as Folder
    A->>R: Book signed inception and initial datum
    F->>R: Fold approved request and deliver checkpoint
    A->>R: Advance checkpoint with signed rotation
```


Every operation, one by one: what cardano-keri 0.7.0 does, and what the version 1 programs did before it.

!!! abstract "Where this page stands"
    Sections headed **In 0.7.0** describe the validators of this release and the
    Lean model they follow. Sections headed **Version 1 (history)** describe the
    programs published on preprod on 2026-07-28, whose validators are no longer in
    the source tree. The poison is in the model only: no validator of 0.7.0 has a
    poison spend. `ckeri` 0.7.0 builds the registry deployment, the booking, the
    fold, the return and the advance; the freeze, the top-up, the conviction and
    the termination are transactions of the validators that run on a local test
    chain, and no command builds them.

A **KERI AID** (Key Event Receipt Infrastructure Autonomic Identifier) has a
signed **KEL** (Key Event Log). cardano-keri does not put the whole KEL on
Cardano. It stores one current checkpoint in a sovereign **UTxO** (unspent
transaction output) identified by a quantity-one token derived from the AID.

## The datum

In the earlier deployed design, `CheckpointDatumV1` was **pure key state** — nine fields, no lifecycle flag (the record was removed from `onchain/lib/cardano_keri/checkpoint/datum.ak` in `7c49bd97`):

- the AID;
- current controller public keys and their weighted threshold;
- commitments to the next controller keys and their next threshold;
- the current KERI witness set and its threshold, called `toad`;
- a Cardano checkpoint sequence; and
- the native KERI sequence.

Lifecycle state lives outside it, in the script role address the token sits at.

The version 2 datum of 0.7.0 adds what the new machine needs: the epoch, `poisoned` (the owner's own lock on the checkpoint), `frozen`, `born_at` (for juvenility: the age a checkpoint must reach before a consumer trusts it), `refund_to` and the top-up mark. The model has no checkpoint expiry field. The three sums of money
— `D_reg` the conviction bond, `B` the freeze bond and the pool of advance
funds — are value, not fields. The version 2 datum is written by the validator in the source tree (`onchain/lib/cardano_keri/checkpoint/datum.ak`).

## Operation status

| Operation | Version 1 (history) | In 0.7.0 |
|---|---|---|
| Register | Creates a bonded checkpoint at sequence zero. No uniqueness rule | A registry request: absence proof, insert and checkpoint mint together; no second first-registration |
| Advance | Applies one genuine witnessed rotation | The rotation selects a bond option. If the pool covers it, the premium `P` goes to the address the submitter names. Otherwise the rotation is unpaid. The refund address stays fixed. |
| Close | Current controllers burn the token and take the refund | **Gone.** There is no owner exit: a checkpoint is alive until it is convicted |
| Freeze | Moves a lagging checkpoint to ARMED for the response window | With a short pool, a successful freeze pays `B` to the address named in the action. The datum sets only its frozen bit to true and keeps the old keys. |
| ClaimFreeze / thaw | Pays the recorded hunter after the deadline; thaw re-posts `B` | **Gone.** No deadline, no claim, no timeout economy |
| Convict | Burns the token on a witnessed irreconcilable fork | A conviction leaves the checkpoint convicted and pays `D_reg` to the eligible commitment’s payee. After termination booking, the consuming registry fold burns the token and makes the AID's key terminal. |
| Poison | — | In the model only: the current quorum declares the epoch compromised. No validator of 0.7.0 implements it |
| Top-up | — | New: anyone adds at least one premium to the pool, once between two rotations. No signature. The only datum change is the top-up mark |

## How a payment arrives

This section describes the code after issue 757, which is in no release up to 0.12.0; those releases pay without the datum.

The builders pay every amount a step owes (the refund of a return, the premium of an advance, the freeze bond, the stake, the convictor's share, the hunter's share, the settlement of a suspension) as one output per step and payee, at the owed address as it was booked, a stake part included. The output holds only ada and a small inline datum that names the spent input it repays: the transaction id and the output index of the checkpoint or request. A settlement pays the claimant the freeze bond and the stake as one output. The datum does not restrict spending by the address's key.

The validators check a payout and a refund differently. A payout to a named payee is one output at the position the transaction names, holding the datum naming the spent checkpoint and not the identifier's registry token. For the convictor's deposit that output holds exactly the deposit in ada and nothing else; for the advance premium and the freeze bond it holds at least the amount owed; at settlement it pays the claimant at least the freeze bond plus the stake. A refund (the conviction's refund and stake to the refund address or the claimant, the return of a request) is counted over every output at the owed address whose datum names the spent input: together they must reach the amount owed. An output naming another input does not count, so one output cannot pay two steps. The validators do not check those outputs for tokens.

Releases up to 0.12.0 accepted a transaction that convicted a checkpoint and returned a request to the same address with one output of the larger of the two amounts: on a devnet, 6,000,000 owed for the conviction and 61,000,000 for the return were met by one output of 61,000,000, and the 6,000,000 stayed with whoever built the transaction. [What the release does](../what-it-does.md#how-a-payment-arrives) tells the whole case, why two convictions cannot share a transaction today, and the two limits of the signer, which refuses a spend of a suspended checkpoint (issue 766) and a payment owed to an address with a stake part (issue 769).

## Register

### Version 1 (history)

Registration is permissionless: anyone may relay a public KERI inception and
fund the escrow. The inception itself determines the keys; the relayer cannot
substitute different controller authority. It has two transactions.

**1. BLAKE3 premint.** The KERI AID is a BLAKE3 digest of the inception bytes
in KERI's saidification form. Plutus has no native BLAKE3 builtin, so a
dedicated Aiken policy performs that expensive check and mints a deterministic
proof token. The token records one fact — *the supplied inception bytes have
the supplied KERI AID* — and grants no identity authority.

**2. Checkpoint mint.** In the deployed generation the checkpoint transaction
(the registry generation books, folds and returns instead, see
[Register in a registry](../user/register-on-a-local-devnet.md)):

1. uses the bare mint redeemer `Register`;
2. includes a zero-lovelace withdrawal from the registration observer;
3. puts the complete `RegistrationEvidence` in that observer's envelope;
4. consumes an input carrying the matching proof token and burns it;
5. verifies the inception's controller signatures and witness receipts over
   the exact event bytes;
6. verifies that the new datum projects the event's AID, keys, thresholds,
   next commitments, witnesses, and `toad`;
7. mints exactly one AID-derived checkpoint token; and
8. creates exactly one output holding the token and the required escrow.

The registry binds an inception's configuration traits (its `c` list, for example `EO`, `DND` or `NB`) as signed and does not interpret them: the check that the datum projects the event reads the list from the event bytes, the datum carries no trait, and no rule of the registry reads one.

The checkpoint and observer programs are delivered by reference; the evidence
is **not** duplicated in the mint redeemer. See
[Observer architecture](observer-architecture.md#registrations-premint-fact-token).

**The duplicate-registration residual.** Registration uses no shared registry
and no absence proof, so two independent transactions can mint live candidates
for the same AID. A consumer must resolve exactly one and fail closed on zero
or several — and it cannot prove no other exists. A holder of some retired
epoch's keys can therefore mint a rival checkpoint and advance it exactly to
their epoch.

### In 0.7.0

Registration becomes a **request** against the registry: it identifies the AID and carries the bonds and a refund address chosen by whoever pays. The constitution requires the controller's booking to validate the inception evidence, and the application mint now does: it verifies the inception at the booking, through an attestation minted in the same transaction. The registry's folder applies the request in a batch, needs nothing from the controller and reads no inception evidence. This does not require the
raw inception to be stored in the request: the
[attestation](follow-one-identity.md#the-booking-shows-the-inception-the-fold-shows-nothing)
authenticates the inception's validity and its initial key state. An identifier may be booked more than once; registry admission supplies checkpoint
uniqueness. The registry's fold checks that the AID has **no leaf**, inserts one, and delivers the checkpoint holding the booking committed. The persistent
leaf prevents a second first-registration of the AID, and there is no revival:
a registered identity stays live until its checkpoint is convicted. See
[the registration guarantee](follow-one-identity.md#what-registration-guarantees)
for the atomic mint/insertion obligation and the model's evidence limits.

The new checkpoint's juvenile window starts at `born_at`, the booking's validity upper bound, which can precede the fold: it is unconsumable until `born_at + W`, and a fold that lands after that has no juvenile period left. That window is
what bounds the stale-key registration above — anyone can advance the
checkpoint onward with the controller's later public rotations, and the moment
that happens the checkpoint's operative key state is the controller's; the refund address chosen at registration does not change, and a conviction pays the bond still held and the remaining pool to it.

## Advance

### Version 1 (history)

Advance moves one KERI rotation into the checkpoint. Anyone may relay it
because the public event and its receipts determine the only valid successor.

The transaction consumes exactly one current checkpoint and creates exactly
one successor with the same quantity-one token, the same complete value, the
Cardano sequence increased by one, and the event's keys, thresholds, next
commitments, witnesses and `toad`.

The heavy checks run in `observer_advance`. They require:

1. the event to continue from the stored prior event;
2. revealed keys to match the stored next-key commitments;
3. both KERI controller thresholds to pass — the event's own and the
   previously committed next threshold;
4. signatures to cover the exact rotation bytes;
5. witness receipts to cover the exact event bytes; and
6. witness-set changes to satisfy the **incoming** witness threshold.

When incoming `toad` is greater than zero, elapsed time and controller
signatures never replace the required receipts. This prevents a controller from
activating an unpublished Cardano-first branch and repairing the KERI history
afterwards.

`ixn`, `dip` and `drt` are rejected: advance requires the type span to read
`rot`.

!!! warning "An unsettled parity question"
    The validator tallies receipts against the **new** witness set and the
    **new** `toad`. Whether `keripy` does the same, or tallies against the
    parent's set, is not established. Epic
    [#320](https://github.com/lambdasistemi/cardano-keri/issues/320) builds the
    oracle that settles it. The two rules disagree exactly on rotations that
    cut or add witnesses — that is, on witness replacement after a compromise.

!!! note "A stated limit: the size of a denominator in a threshold"
    The attested generation admits a weight of any denominator within the 1,024-byte event cap (answer A-013), and the chain
    refuses none for its size. Reading a long denominator costs memory and steps, so a very long one does not fit a transaction.
    The builder checks the units a transaction would declare against the limits of a transaction before it submits, and
    refuses when they are over. The limits are measured on the local chain, in whole transactions, for the largest eligible event
    shapes (two keys, the weight 1 beside a zero weight over the denominator, no next keys, no witnesses), against 16.5 million
    units of memory and 10 billion steps. The builder declares 10% above the units a transaction used, and the sum of those
    declarations must fit.

    Three different figures are given, and they are not the same thing:

    | operation | limit the builder states (conservative) | largest settlement observed | fits at the units it used | largest admitted |
    |---|---|---|---|---|
    | the booking of an inception | 673 denominator digits | 674 digits | all 717 digits (15.6 million of 16.5 million memory) | 717 digits |
    | the attested advance of a rotation | 556 denominator digits | 564 digits | 658 to 664 digits, by keys and run | 664 digits |

    The stated limit is the lowest count measured to settle with the margin, in any run; it is a summary, not a rule, and the
    builder gates by the units a transaction would declare and not by a digit count. The observed settlements are the largest that
    settled in some run. The raw range is the count of digits that fit before the margin is added: the cost depends on the bytes of the event
    and not only on their count (the same digit count cost about 12 thousand units of memory less in a second run with the same keys,
    and 631 digits cost less than 630 with one set of keys), so the cutoff is a range across keys and runs. Every digit count from 540
    to 664 was evaluated one by one with two sets of keys; the verdicts within each run were contiguous. The memory dimension is the
    one that was over in every measured refusal; the steps stayed within their limit.

    The digits counted are those of the denominator as an integer. The text of a weight in the signed event may be longer, because
    leading zeros, spaces and signs are part of the signed text: the refusal states both the decimal digits of the integer and the bytes
    of the longest threshold text as signed.

    A booking refused for the units it would declare is refused before it is submitted. The receipt of a refused `ckeri registry register`
    says which of its earlier transactions settled and which were only staged: the fields of the certificates (`certificate-N-transaction`,
    `certificate-N-output`, `certificate-N-fee`, `certificate-N-evaluated-units`), of the premint (`premint-transaction`, `premint-fee`,
    `proof-output`, `premint-evaluated-units`) stand at the top of the receipt for the transactions that settled, and under its `expected`
    field for those that were only staged. The cost of the booking and of the advance grows with the anchor of the event, so an event
    whose anchor is longer than about 1,030 bytes is refused by cost at the booking: the limit is measured and stated on the
    [costs page](chunk-certificate-costs.md#what-the-binding-cost-limits), not a rule of the model. The conviction of a rival rotation reads
    the same denominator with the same reader; it has not been run whole at these sizes, so no limit is stated for it (an estimate
    from the cost of its reader alone puts it near 15 million of the 16.5 million units of memory at the largest size).

    The installed `ckeri registry advance` command reports the same refusal for a rotation, with the rotation limit (a refusal for the
    units the advance would declare, naming the dimension, the integer digits and the signed text bytes of the longest denominator, and
    that the advance was not submitted and nothing was spent). What has been tested is the wording, by unit examples, and the budget check
    around the library's attested advance on a devnet. The installed command itself has not been run past its writer-evidence step on a
    devnet: it reads the events that wrote the live checkpoint from a Koios provider, and a node socket shows no transaction history, so a
    devnet run stops at `writer-evidence-missing` before the budget check.

### In 0.7.0

Registration becomes a **request** against the registry: it identifies the AID and carries the bonds and a refund address chosen by whoever pays. The constitution requires the controller's booking to validate the inception evidence, and the application mint now does: it verifies the inception at the booking, through an attestation minted in the same transaction. The registry's folder applies the request in a batch, needs nothing from the controller and reads no inception evidence. This does not require the
raw inception to be stored in the request: the
[attestation](follow-one-identity.md#the-booking-shows-the-inception-the-fold-shows-nothing)
authenticates the inception's validity and its initial key state. An identifier may be booked more than once; registry admission supplies checkpoint
uniqueness. The registry's fold checks that the AID has **no leaf**, inserts one, and delivers the checkpoint holding the booking committed. The persistent
leaf prevents a second first-registration of the AID, and there is no revival:
a registered identity stays live until its checkpoint is convicted. See
[the registration guarantee](follow-one-identity.md#what-registration-guarantees)
for the atomic mint/insertion obligation and the model's evidence limits.

The new checkpoint's juvenile window starts at `born_at`, the booking's validity upper bound, which can precede the fold: it is unconsumable until `born_at + W`, and a fold that lands after that has no juvenile period left. That window is
what bounds the stale-key registration above — anyone can advance the
checkpoint onward with the controller's later public rotations, and the moment
that happens the checkpoint's operative key state is the controller's; the refund address chosen at registration does not change, and a conviction pays the bond still held and the remaining pool to it.

## Advance: bond option and premium

### Version 1 (history)

Advance moves one KERI rotation into the checkpoint. Anyone may relay it
because the public event and its receipts determine the only valid successor.

The transaction consumes exactly one current checkpoint and creates exactly
one successor with the same quantity-one token, the same complete value, the
Cardano sequence increased by one, and the event's keys, thresholds, next
commitments, witnesses and `toad`.

The heavy checks run in `observer_advance`. They require:

1. the event to continue from the stored prior event;
2. revealed keys to match the stored next-key commitments;
3. both KERI controller thresholds to pass — the event's own and the
   previously committed next threshold;
4. signatures to cover the exact rotation bytes;
5. witness receipts to cover the exact event bytes; and
6. witness-set changes to satisfy the **incoming** witness threshold.

When incoming `toad` is greater than zero, elapsed time and controller
signatures never replace the required receipts. This prevents a controller from
activating an unpublished Cardano-first branch and repairing the KERI history
afterwards.

`ixn`, `dip` and `drt` are rejected: advance requires the type span to read
`rot`.

!!! warning "An unsettled parity question"
    The validator tallies receipts against the **new** witness set and the
    **new** `toad`. Whether `keripy` does the same, or tallies against the
    parent's set, is not established. Epic
    [#320](https://github.com/lambdasistemi/cardano-keri/issues/320) builds the
    oracle that settles it. The two rules disagree exactly on rotations that
    cut or add witnesses — that is, on witness replacement after a compromise.


### In 0.7.0

The predicate is unchanged. What is added is everything around it:

- a **bond option** — `keep`, or `deposit` (the unfreeze: refill `B` after a freeze paid it to the payee the freeze named). There is no withdraw;
- the **premium** `P` paid from the pool to the payee the transaction names,
  when the pool covers it. An unpaid rotation is still a valid rotation: no rotation requires the pool to cover the premium;
- in the model, the **poison cleared**, unconditionally (0.7.0 has no poison).

A `deposit` travels in **a message signed by the keys of the epoch the rotation
opens**. A relayer landing the owner's public rotation therefore
cannot unfreeze her. Absent means keep. No rotation changes the refund address:
it is chosen by whoever pays the registration and fixed for the checkpoint's
whole life.

## Close

### Version 1 (history)

Close is the controller-authorized retirement path. Its signed evidence binds
the network, checkpoint policy, exact checkpoint input reference, AID and
current sequence, refund address, and current controller threshold. The
transaction consumes the exact checkpoint, satisfies the current weighted
threshold, burns the quantity-one token, creates no successor, and refunds the
complete remaining value to the signed address.

Binding the input reference makes the authorization single-use. Binding the
refund address prevents a transaction builder from redirecting the escrow.

**The exposure it leaves.** Close answers to the *current* keys, so a thief who
steals them can burn the identity and take the escrow. The signed refund
address limits where the money goes but not whether the identity dies.

### In 0.7.0

There is no close. The owner keeps her checkpoint alive — bonds, rotations,
unfreezing — until it is convicted; a relying party sees a checkpoint that
is alive, convicted, which consumers refuse, or gone, its key terminal, once the terminating fold has run. The current-key thief loses the close entirely:
in the model the only Cardano power the current keys retain is the poison,
which 0.7.0 does not implement, and a rotation clears that.

There is no pause, no parking and no revival. Only a conviction is final.
Whether an owner who stops maintaining a checkpoint should recover its bonds
and pool is an open economic question: today they leave a live checkpoint
only through rotation premiums, a freeze and conviction.

## Freeze

### Version 1 (history)

Freeze is a public challenge to a checkpoint that KERI evidence shows is
behind. The thin checkpoint requires an `observer_enforcement` withdrawal,
which proves the contested rotation belongs to the same AID, continues from the
recorded event, is strictly ahead of the tip, reveals committed keys, satisfies
its controller threshold, and carries enough receipts. The checkpoint moves to
ARMED — a different role address, so consumers fail closed — with the hunter
and a deadline recorded, and the complete escrow preserved.

A response is not an owner-only command: it is the same ordinary advance,
applied before the deadline. Evidence is bound to the challenged tip, so after
a response the old proof is stale and a new round needs fresh evidence at the
new sequence.

### In 0.7.0

Freeze survives, with a different job. It is not a punishment for lag — the
party who can prove a later witnessed rotation can simply **land** it, which leaves the checkpoint fresh and costs the owner at most the premium from the pool, so paying for the
freeze instead would pay for the harmful move.

Instead a hunter freezes only when the owner's **pool is short** and the checkpoint is neither frozen nor poisoned: the hunter presents a later witnessed rotation with a freeze attestation for the spent checkpoint, and `B` goes to the payee the freeze names. The datum changes only its frozen bit to true, so the old keys stay. A depositing rotation clears the bit and restores `B`. There is no deadline, no claim, no thaw window: the owner comes back by
a rotation with `deposit`, which restores `B`.

There is no ARMED, no FROZEN role address, no recorded hunter in the datum, and
no timeout.

## Poison — in the model, not in 0.7.0

A poison is the current quorum's declaration that this epoch is compromised.
The current key quorum authorizes it at `cur_threshold`; the model does not yet specify the bytes they sign, and no validator implements the poison spend. It is never
witnessed, because it is a Cardano-side declaration and not a projected KERI
event.

Its effect is one bit. The checkpoint becomes unconsumable. From a poisoned live checkpoint the machine still allows a rotation with its evidence, a top-up while its mark is clear, and a conviction with an eligible commitment; there is no close. A second poison and a freeze are refused — those two require the epoch still clean.
Consumer authorization fails because the checkpoint is unconsumable. A
rotation clears the poison.

Two properties are worth stating precisely:

- **The threshold matters.** One stolen member key of a `k`-of-`n` group cannot
  poison. In KERI an event signed below threshold is invalid rather than
  duplicitous, so a single-key poison would assert more than KERI does.
- **It is epoch-local.** Any witnessed rotation clears it, because possession
  of the next keys is control by KERI's own rule. It serves the window between
  detection and rotation, and the case of lost next keys where no rotation will
  ever come. It does not serve next-key theft, where the thief's rotation *is*
  control.

## Convict

### Version 1 (history)

`convict_predicate` accepts a **second** rotation at the tip's `native_sn` that
reveals exactly the tip's current keys, is signed at `cur_threshold`, carries
receipts from at least `toad` of the tip's witnesses, and differs in content. It
needs no history, because the revealed keys *are* the current keys. On the
shipped machine this burns the token and leaves no successor, and the CLI
exposes no command for it.

### In 0.7.0

The transaction producing the conviction output must mint both the enforcement and entitlement attestations for the spent checkpoint. The conviction reveals a commitment opened beforehand, within its window and naming this identifier, deployment and key state, together with a rival rotation, which the validator of 0.7.0 compares with the spent checkpoint (the same identifier and position, the revealed keys, a quorum under the checkpoint's signing rule, receipts under its witness rule and a different next commitment; the model's rule, a rival valid under its own rules against the previous commitments, is in the on-chain library and no validator calls it yet); the commitment's payee takes `D_reg` in full, and the freeze bond still held (none when frozen) and the pool go to the refund address. The checkpoint is then convicted: the output and the token stay, consumers refuse it, and there is **no local transition out** — no rotate, no poison, no freeze, no top-up. A termination booking then moves the convicted checkpoint's output into the termination request, and only the fold that consumes that request burns the token and makes the key terminal.

Terminality is not severity. KERI has no event that un-duplicates an
identifier: superseding recovery is a rotation over an interaction, by rule and
not by duplicity, while two establishment events at one sequence is duplicity
and KERI's only answer is permanent distrust. A clearable conviction would be
the chain inventing a recovery KERI lacks.

Producing the evidence is narrow: only a holder of the pre-committed keys could have signed the second rotation, and each rotation needs the receipts of its own derived witnesses at its own threshold; in the model, a registry with a witness fault bound also requires the outgoing minimum of the earlier witnesses on each, so the two receipt sets overlap in more than F of them. Presenting it is not: once the evidence exists, any party that holds the duplicity proof and an eligible commitment can submit the conviction. The residual is real and bounded: a
next-key thief needs, in such a registry and once the checkpoint validator asks
for that minimum ([#573](https://github.com/lambdasistemi/cardano-keri/issues/573); it does not yet), the outgoing minimum of the earlier
witnesses, and can then convict the identity she
already controls under KERI and take `D_reg` on the way out. Exposure is
`D_reg` and the witness set the controller chose.

## Top-up

**Top-up** adds value to the pool, at least one premium `P` at a time and only
once between two rotations. No signature, anyone. It is how a friend, an
employer or a consortium pays for an identity's maintenance. A top-up spends the
checkpoint output, so a stream of tiny ones could keep the controller's own
rotation and the hunters' transactions from landing; the datum therefore carries
a top-up mark that a top-up sets and every rotation clears, and a second top-up
before the next rotation is refused. Registration asks for the same minimum: the
first pool is at least `P`.

## What is off chain

The ledger validates the event presented for a transition. It does not:

- discover new KERI events by itself;
- store or replay the entire KEL;
- operate KERI witnesses;
- decide whether an unseen event exists; or
- submit transactions.

[Hunters](../design/super-watcher.md), controllers and ordinary relayers
discover evidence off chain. They do not become trusted authorities: the
on-chain validators accept or reject the supplied bytes.
