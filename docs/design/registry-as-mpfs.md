# The registry and retained identity outputs

As an identity owner, I keep my checkpoint — bonds, rotations,
unfreezing — until it is convicted; there is no owner exit, no parking and no
revival. As a relying party, I see a checkpoint that is live, claimed,
suspended or convicted, and I consume only a live one. As a folder, I can process a booked request without becoming the identity's controller. The application mint verifies the KERI inception premise at the booking, as the constitution assigns, through an attestation minted in the same transaction; the fold reads no inception evidence. It runs on local test chains.

These are model guarantees under their stated premises. The simulators execute
model transactions; they do not establish Aiken, builder or deployed conformance.
The [no owner exit revision](https://github.com/lambdasistemi/cardano-keri/issues/493)
and the [correspondence register](https://github.com/lambdasistemi/cardano-keri/issues/435)
own the lifecycle revision; the earlier
[parking revision](https://github.com/lambdasistemi/cardano-keri/issues/437) is superseded. The
[earlier design record](https://github.com/lambdasistemi/cardano-keri/blob/70f3fc800fb3e49f9eb55584b62a2c87a82eb08d/docs/design/registry-as-mpfs.md)
remains historical; its replaced lifecycle and economic claims are not current guarantees.

## Where the registry is built

The model imports the public Singular commit
`9607477bd9f70a24d04d847bb428f80e3c19f13b`, tree
`7887796694dbe3617021e588dff27b8da5050a6a`, under Lean 4.27.0.
Singular defines the [shared fold](https://lambdasistemi.github.io/singular/docs/folding-requests/) and [permanent termination](https://lambdasistemi.github.io/singular/docs/retirement/). KERI requires `retractTime = 0`. Until the booking deadline a fold can consume the approved registration. From the deadline, `Registry.returnRequests` checks the registration and refund balance. Termination has its own custody and payment rules.

`Registry.Sys.toWorld` projects KERI carriers and pending entries to the
imported `Singular.World`. Registration booking and termination booking invoke
its actual judgments. `Registry.fold` invokes `Singular.foldAccepted`, then
reconstructs the KERI state and checks that its projection equals the returned
world. `RegistryAgreement.lean` binds this correspondence. KERI retains its
own admission, authorization, custody metadata and addressed local flows.

```mermaid
flowchart TD
  Request[Complete registration booking] --> Fold[Accepted economic fold]
  Fold --> Live[Live carrier and active key]
  Live -->|Checkpoint spend accepts one conflicting rival against the spent tip| Convicted[Convicted carrier]
  Convicted --> Booked[Whole pending termination entry]
  Booked -->|Matching consuming fold| KeyTerminal[Key terminal and burned token]
```

In the Lean model, a reachable conviction establishes duplicity for the rival
the convictor presents. Given authenticated openings of both signed bodies, a
sibling at the same position that this registry would have admitted as the
rotation passes the comparison when its own digest
differs from the live writer’s. A second decoding of the same body has the
same digest. Production validators still need to establish these openings. The convictor must also reveal the matching open
commitment and mint one enforcement token and one entitlement token for this spend. The Singular folder
processes the resulting request.

| Evidence at the conviction spend | Guarantee |
| --- | --- |
| Authenticated openings of the live writer and the valid rival | Their own event digests identify their signed bodies. A different digest at the same position passes the conflict test. The booking, by the controller or a benefactor, or the submitter’s advance must establish the installed writer identity. The convictor supplies the rival’s evidence. The on-chain writer-digest mechanism remains open. |

## The machine (`Registry.lean`)

`Sys` contains the generation, imported configuration and trie, carriers,
registration bookings, complete termination entries, treasury, permanent
AID/token bindings and next token counter. A carrier stores its original
holding, AID, token and minimum ADA. A carrier gains a conviction receipt
when the checkpoint spend convicts it. The termination entry retains that
receipt, the complete booking and the original carrier metadata.

| Action | Given | When | Then |
| --- | --- | --- | --- |
| Registration booking | The key's KERI inception evidence, and a complete generic booking with carrier value at least `Mc + D` (minimum ADA, then the checkpoint's deposit and freeze bond, then the initial pool the registrant chooses) and the configured tip | `bookRegistration` accepts; a carrier one lovelace short is refused, and so is a key without its inception evidence | The request is pending; no carrier has been created yet. Every pending request belongs to a key whose inception was shown. |
| Registration fold | Reachable state, the matching generation/plugin and an accepted imported economic transaction. No inception evidence: the booking showed it | `fold` consumes the booking | A carrier and permanent AID/token binding are installed with the committed holding. |
| Convict carrier | A carrier that is not convicted and an observation of its checkpoint spend with an accepted rival | `convictCkpt` accepts | Retain a convicted carrier and the active registry key. |
| Book termination | That convicted carrier and an exactly matching generic booking | `bookTermination` accepts | Move custody into the whole pending entry; retain its token/key/original holding association. |
| Complete termination | A reachable pending entry and accepted consuming fold | `fold` consumes that request | Remove that pending entry, burn its active token and make its key terminal. Unconsumed entries remain whole. |
| Registration return | A booked registration that was not folded, a transaction whose whole validity interval starts at or after the request's deadline (booking validity upper bound plus the processing window), and an accepted imported rejection | `returnRequests` accepts, with no signature; before the deadline it refuses, and a pending termination is never a member | The refund address receives, in the outputs that name the returned request, at least the contents less the declared tip (the builders pay one ada-only output with a small inline datum; several returns to one address are several outputs); only the returned registrations leave the pool and all other custody is unchanged. |

Registration booking reads `Env.inception` from the mint indexed by the
request’s transaction. The controller's application mint must read the ledger
transaction that creates the request at that output index. At conviction, `Env.convictedSpend`
reads the observed spend for the carrier’s AID. It checks that the tip names
that AID and that the rival passes the checkpoint comparison. The resulting
receipt identifies the convicted checkpoint's output by transaction and index and records
the tip’s epoch and sequence number. The checkpoint model accounts for the
bond and pool payments at that spend.

`Carrier.original` is the stable imported holding descriptor retained as
provenance. It does not prove equality with the complete serialized, evolving
Checkpoint datum or a current ledger output reference. At booking, `bookTermination` compares the request’s convicted reference,
AID, epoch and sequence number with the receipt on the carrier.

### Technical premise: discovery of booked requests

The registration journey in `lean/CardanoKeri/RegistryLifecycleExamples.lean`
(`registration_journey`) supplies the unspent booking (`registrationUnspent`)
and the fold transaction directly. How a folder obtains that booking is not
stated by the model; it is a premise of the technical layer, declared here.

- The provider returns the unspent outputs that carry the approval policy of the
  registry's application. `ckeri registry fold` without `--pending` hands that
  read to Singular's own discovery (`attemptFold` with no named request, which
  calls `discoverPending`), and the folder selects the requests to fold among
  the answer as Singular does: greatest take first, the first request of a key,
  the largest batch that fits. With `--pending`, Singular folds exactly the
  requests named.
- Completeness of the provider's answer costs liveness only, never safety. The
  validator checks every input a fold is given, so a provider that omits a
  request leaves it unspent, to be folded later or returned after its deadline.
- The pinned Singular model (`SingularApplicationHeld`, revision
  `9607477bd9f70a24d04d847bb428f80e3c19f13b`) states no discovery and nothing
  that conflicts: it declares provider completeness external
  (`Statements.lean`, `public_fold_constructed`: "Actual provider completeness
  ... remain external"; `History.lean`: "complete UTxO ... correspondence remain
  external debts"; `Client.lean`: `pendingAuthentic` is a "public role/data
  check, not complete-provider certification").

## What registration guarantees

Given a reachable Registry state, the model preserves unique carrier and
pending custody, permanent bindings and the imported world's invariant.
A second successful first-registration cannot replace an active or terminal
key. There is no park and no revival, so no local step mints a new
incarnation. These guarantees are scoped to one model registry.

`RegistryReach.lean` proves that every reachable state is well-formed.
`RegistryCustody.lean` proves custody: a successful action that does not
consume a pending request leaves its stored record unchanged; in a well-formed
state a pending request has its token binding, an active leaf and exactly one
token, and a terminal key has no carrier and no pending request; in a reachable
state an active key is held in exactly one place. `RegistryBurns.lean` proves
what a fold that consumes a pending request does: the entry is removed, the key
is terminal, one unit of its Singular tag is burned and no output carries that
tag. That only a fold changes a leaf is proved in `RegistryGoals.lean`.
`RegistryMetadata.lean` separates the application-owned clauses of
well-formedness and recovers the whole invariant from them when the imported
world is reachable, the trie keys are unique and the alias and leaf domain is
exact; `RegistryFold.lean` proves that a successful fold of a well-formed state
yields a well-formed state, that domain included. `RegistryCompleteness.lean`
proves that a fold of a reachable state whose registrations are authorized and
which the imported registry accepts, at the current generation and application
policy, is accepted by the adapter with exactly the projected successor.
`RegistryAuthorization.lean` proves that every pending request of a reachable
state retains an earlier conviction at its key under the coarse duplicity
premise. The numbered public consequences and inversions remain in
`RegistryGoals.lean`.

An active key is not a consumer authorization. The reader must inspect the
application output and enforce the consumer contract. The model fixes the token bytes (`ConsumerBytes.lean`) and the canonical registry selection by the consumer's own context (`ConsumerIdentity.lean`; [consumer authentication](https://github.com/lambdasistemi/cardano-keri/issues/439), closed). What a named release provider and a reader's exact chain point supply is not settled by the model.

## Checkpoint and the associated system

`Checkpoint.lean` owns the funded local lifecycle. At conviction the observer
compares the rival with the spent tip. `Duplicity.lean` defines KERI duplicity
for the two events the environment supplies. The lifecycle also covers rotation,
the signed deposit intent (an environment premise whose bytes are in
`CheckpointDeposit.lean`), conviction and freeze bonds, pool, refund address,
poison, freeze and juvenility. There is no `close` and no `reopen`: a
checkpoint leaves the live states only by conviction. The proved
`consumableStateB` mirror refuses a convicted checkpoint and the state of a terminal key.

`SysStep` adds the actual registered origin and pending request association.
`CheckpointCertificate.lean` replays Registry history under the stored
parameters, environment and initial configuration. Registration requires an
actual accepted registration. Booking binds the request reference, AID, token,
key state and complete entry to the origin. Completion needs an accepted fold
consuming that exact entry. A valid receipt for a different request in the same
context is insufficient. A locally convicted state has no local exit.

`CheckpointCompletionGoals.lean` states these receipt consequences.
`CheckpointSystemFixtures.lean` supplies connected registration, rotation,
conviction, booking and completion journeys, including a mixed fold and
other-request refusals. The page's associated-system panel shows both addressed
Checkpoint flow and Registry flow beside their full states.

## Booking and fold economics

Every payment of a checkpoint's life, with its source, recipient, amount and transaction, is in one table on [who pays and who is paid](checkpoint-payments.md).

Given `Mr + tip ≤ Mc`, booking splits the carrier minimum ADA exactly:

- `Mr + tip` funds the termination request.
- `Mc - Mr - tip` is the booker's premium.
- The booking fee is paid separately by the booker.

A live carrier retains `Mc`; it cannot pay that value to a reaper. Booking needs
conviction first. `Samaritan.booker_nonloss_iff` compares the premium with the
booking fee. There is no unconditional promise that a booker makes a profit.

The imported fold accounts for actual inputs, outputs, fees and donation.
Registration delivers the declared carrier ADA, destination and datum to the
token-bearing output and routes registration cost to treasury. Termination
creates no carrier output: request ADA less declared tip goes to treasury,
which is `Mr` for a matching KERI booking. Declared tips are ordinary value
subject to transaction accounting, not an automatic payment to a named person.
`termination_fold_accounting` and `self_fold_addressed_accounting` use those
values. The latter requires all ordinary outputs at the named address, matching
booking data and its other explicit transaction premises. A fold does not
promise an automatic refund of `Mr` to the booker. Booking conservation and
addressed self-fold accounting are different claims.

## KERI's application on the public registry

As a KERI registration requester, I book a request that the public Singular
registry `singular_state(A_keri)` can fold into my checkpoint, and I know in
advance what the fold or a later return does with my money and where my
checkpoint will live. The public registry checks only that each folded request
carries the registration approval its holding commits to, and that the holding
holds at least the committed deposit. Everything else is KERI's application,
stated in `lean/CardanoKeri/Application.lean` against the public model
`models/singular-application-held` at the pin above.
This section states the model's rule, which the merged code follows: the validators check the
inception and the initial state at the booking, and the fold command supplies no
inception. It runs on local test chains.
The Lean revision, the pin, the compiler and the script hashes and sizes of this
generation are on [the identities of this generation](../architecture/registry-identities.md).

The application address holds only configuration records and requests. A
delivered checkpoint lives at the checkpoint validator's own address, where its
lifecycle (advance, conviction, freeze, top-up and the steps of a claim in the source tree; the model adds poison, which has no spend arm yet) spends it as the
checkpoint and economic models state; the application never spends it. The one
exception is the convicted checkpoint's output, which a conviction leaves there: only a termination
booking releases it, as the next section shows.
The constitution assigns the application's validation of a request, the inception first, to the mint of the booking, whether the controller or a benefactor books, and the fold to the application-ignorant Singular folder. The application mint verifies the inception and the delivered initial state at the booking, through an attestation minted in the same transaction (`Application.bookRegistration`); the fold consumes the admitted request and reads no inception evidence. It runs on local test chains.

- **The configuration record.** Each registry's genesis transaction mints one
  configuration record at the application address, holding the registration
  cost, minimum tip, processing time, booking width, `retractTime = 0` and the
  credential of the checkpoint validator. A registry whose state policy is not
  `state(A_keri)` gets none (`creation_refuses_foreign_state_policy`,
  `configuration_refuses_retraction`).
- **Booking.** The booking reads the record by reference and mints exactly one
  registration approval. The same transaction must mint one booking attestation
  named for the application policy, request output index, initial datum and deposit.
  The approval commits the registry, the AID's key, the
  checkpoint validator's credential from the record as the holding address
  (never the application address), the hash of the initial checkpoint datum
  and the deposit, which is the whole carrier the checkpoint will hold: at
  least the minimum ADA plus the registry's deposit. The request carries that
  datum itself and holds exactly
  the deposit, the registration cost and the minimum tip (`booking_inversion`,
  `booking_refuses_missing_inception`,
  `registration_approval_requires_inception`,
  `booking_refuses_foreign_registry`, `booking_refuses_application_holding`,
  `booking_refuses_other_holding`, `booking_refuses_short_deposit`,
  `booking_refuses_inexact_contents`).
- **Spending a request.** Until its deadline, the booking's validity upper
  bound plus the processing time, a request is spent only by a fold that
  delivers the committed holding: at the checkpoint validator's credential the
  record names, with the committed initial datum, exactly the deposit and the
  one new active token. From the deadline anyone may return it, paying the
  refund address everything but the tip, in outputs that name the request
  (`registration_spend_is_fold_or_return`, `before_deadline_only_fold`,
  `fold_delivers_to_checkpoint_validator`, `return_pays_refund_address`,
  `fold_refuses_inexact_holding`). With `retractTime = 0` the two windows are
  the public model's processing and cleanup phases (`windows_are_upstream_phases`).
- **How a payment arrives.** This describes the code after issue 757, which
  is in no release up to 0.12.0; those releases pay without the datum. The
  builders pay each step that owes an address one output per step and payee, at
  the address as it was booked: ada alone and a small inline datum naming the
  spent input it repays, the transaction id and the output index. The
  validators check a payout and a refund differently. A payout to a named payee
  is one output at the position the transaction names, holding the datum naming
  the spent checkpoint and not the identifier's registry token. For the
  convictor's deposit that output holds exactly the deposit in ada and nothing else; for
  the advance premium and the freeze bond it holds at least the amount owed; at
  settlement it pays the claimant at least the freeze bond plus the stake. A
  refund (the conviction's refund and stake, the return of a request) is
  counted over every output at the owed address whose datum names the spent
  input; together they must reach the amount owed, an output naming another
  input does not count, so one output cannot pay two steps, and the validators
  do not check those outputs for tokens. The datum does not restrict spending
  by the address's key. The case this closes, and the limits of the signer, are
  on [what the release does](../what-it-does.md#how-a-payment-arrives).
- **What a folder supplies.** Nothing of KERI's. A fold or a return reads no
  inception evidence (`only_booking_reads_inception`). The fold that
  Singular's client builds from the registry and one booked request is
  accepted once KERI's adapter adds three things, all computed from the chain:
  the configuration record read by reference, the treasury donation of the
  registration cost, and the application's redeemer naming the request and its
  new holding (`public_fold_accepted`, `fold_refuses_unread_record`).
- **The initial checkpoint state.** The booking is refused unless the initial
  datum the request carries is exactly
  the state the checkpoint model's registration step writes for the request:
  the version 2 `Live` datum of the AID whose key the request names, at
  sequence number and epoch 0, neither poisoned, frozen nor topped up, born at
  the booking's validity upper bound and refunding to the ledger bytes of the
  refund address the request names; its pool, the deposit less the minimum
  ADA, the checkpoint deposit and the freeze bond, covers at least one premium.
  A booking committing any other sequence number, epoch, flag, birth slot,
  refund address, AID or a convicted checkpoint, a refund address no checkpoint
  can record, or a pool below one premium, is refused
  (`booking_initial_state`, `booked_initial_state`,
  `initialState_is_registration`, `booking_refuses_other_state`,
  `booking_refuses_other_aid`, `booking_refuses_pool_below_premium`,
  `booking_refuses_unrecorded_refund`). A fold validates none of this again:
  it delivers the committed datum, and a holding with another datum or at
  another address is refused (`fold_delivers_committed`,
  `fold_refuses_other_datum`, `fold_refuses_other_address`). So the
  delivered checkpoint is the initial state, and no fold can deliver a
  checkpoint with another birth slot or one that claims a key state the KEL
  never reached (`fold_delivers_initial_state`, `delivered_initial_state`). The
  juvenility window runs from the booking, so a fold that lands after it delivers
  a checkpoint that a consumer accepts at once. The
  booking attestation binds the initial datum. Verification that its key
  material comes from the signed inception is a premise discharged by the
  booking evidence policy in the controller’s transaction. One transaction folds at most one registration request in the on-chain
  realization; that is a declared limit of the realization, not of the model.
- **A genuine checkpoint.** What a fold delivers for a booked request is a
  genuine checkpoint: at the checkpoint validator, not the application address;
  holding the one active token of the AID's key under a registry of
  `state(A_keri)`; carrying the version 2 datum the request committed; holding
  exactly the deposit (`delivered_is_genuine`, `before_deadline_delivers_genuine`,
  `genuine_holds_committed_datum`). A consumer whose context names the same
  checkpoint credential, registry and AID accepts it exactly when the written
  state is consumable (`genuine_checkpoint_consumable_iff`). No input the
  application spends at its own address is a checkpoint
  (`no_application_input_is_a_checkpoint`).
- **The closed mint.** Everything a transaction mints or burns under the
  application policy is exactly what its actions justify: one configuration
  token per created record, one registration approval per booked output, one
  termination approval per termination booking, one approval burned per fold
  or return, one termination approval burned per terminating fold. Each booked
  output is booked once. An approval minted without a booking, a second
  booking of one output, or any other token under the application policy is
  refused (`accepted_mint_is_justified`, `accepted_books_once`,
  `mint_without_booking_refused`, `duplicate_booking_refused`).
- **The treasury.** A fold's ledger `treasury_donation` is at least the
  registration costs of the registration requests it folds and, for each
  termination request it folds, the request's lovelace less the minimum tip
  (`treasury_covers_registration_costs`, `folded_cost_in_donation`,
  `termination_fold_donates`). The tip is what the folder may keep.
- **Termination custody.** A termination request has no deadline and is spent
  only by a fold that reads the configuration record by reference and burns
  its termination approval and its active token while the state policy runs
  (`termination_only_by_fold`).

```mermaid
flowchart LR
  Genesis[Registry genesis] --> Record[Configuration record: parameters and checkpoint validator]
  Record -. read by reference .-> Book[Booking: inception evidence, initial state, one approval, exact contents, holding at the checkpoint validator]
  Book -->|by the deadline| Fold[Fold: delivers the committed holding, exactly the deposit; donation covers the registration cost]
  Book -->|from the deadline| Return[Return: refund address paid all but the tip]
  Fold --> Checkpoint[Genuine checkpoint at the checkpoint validator]
  Checkpoint --> Lifecycle[Advance, conviction, freeze, top-up and a claim by the checkpoint validator; poison is modelled, no spend arm yet]
```

### Making a convicted checkpoint's key terminal

As a relying party, I want the key of a convicted checkpoint to become terminal for good in its registry, so that no checkpoint for its key
can ever be served again, and I want nobody to be able to end an identity whose
checkpoint was not convicted. As anyone watching the chain, I can carry a convicted checkpoint's termination through the booking and the fold myself, without anyone's signature, and keep what the booking frees as my premium.

The key becoming terminal takes three transactions. A conviction, on the checkpoint
validator, pays the convictor and the refund address, each in outputs that name the convicted checkpoint, and leaves the
convicted checkpoint's output at the checkpoint validator's address: a convicted datum,
exactly the registry's minimum ADA and the registry's active token. A
termination booking, open to anyone, spends that output, mints exactly
one termination approval of the registry and of the key of the datum's AID, and
places the termination request at the application address with an empty datum,
exactly the active token and the approval, holding the economic termination
carrier plus the registry's minimum tip. The booker keeps the rest of the
minimum ADA, which is the economic booking premium. A terminating fold then
spends the request, burns the approval and the active token, donates the
request less the tip to the treasury, and the public registry makes the key
terminal.

```mermaid
sequenceDiagram
  participant Convictor
  participant Checkpoint as Checkpoint validator
  participant Booker as Anyone (booker)
  participant Application as KERI application
  participant Registry as Public registry
  Convictor->>Checkpoint: conviction with the committed rival
  Checkpoint-->>Checkpoint: leaves the convicted output: minimum ADA, active token
  Booker->>Checkpoint: spend the convicted output
  Checkpoint-->>Booker: released only if one termination approval of its key is minted
  Booker->>Application: book the termination
  Application-->>Application: mints one approval, places the request (carrier plus tip)
  Booker->>Registry: terminating fold of the request
  Registry-->>Registry: burns the approval and the active token, the key becomes terminal
```

The guarantees, each a theorem of `lean/CardanoKeri/ApplicationGoals.lean`, under the premises of its statement: an accepted application observation; that no other preimage hashes to the termination approval's name, where the approval is read; a checkpoint state realized as reachable, where the conviction is read; and an accepted step of the public registry's history with the finite encoding and collision-freedom premises for the key's active role, where the terminal key and its permanence are read:

- **No termination without a conviction.** A termination approval is minted
  only by a booking of exactly that registry and key, which spends, once, an
  output at the checkpoint validator holding exactly the minimum ADA and the
  key's one active token and carrying the convicted datum of an AID
  whose key it is; exactly one approval is minted. Where the checkpoint
  validator realizes the checkpoint model, that output's checkpoint was
  convicted by comparing the committed rival with its spent tip
  (`termination_approval_requires_booking`,
  `termination_approval_requires_checkpoint_convicted`,
  `termination_approval_requires_conviction`, and in the checkpoint model
  `checkpoint_convicted_only_by_conviction` and
  `reachable_checkpoint_convicted`).
- **The checkpoint validator releases a convicted output only into a booking.**
  Its one spend of a convicted output requires exactly one termination approval
  of its key to be minted, which the application mints only in a booking
  (`convicted_output_released_only_into_booking`).
- **The request is what the fold consumes.** The booking places an output of exactly the
  shape the spend of a termination request requires, holding the economic carrier plus the
  minimum tip (`termination_booking_inversion`); a later fold spends it only when it also reads the configuration record by reference, burns the termination approval and the active token and runs the state policy (`spendTermination`).
- **The money is the economic model's.** The request holds what the economic
  booking puts into the request and the booker keeps the economic premium
  (`termination_booking_matches_reap`, when the registry's economic tip is the configuration record's minimum tip); the fold's donation is the economic
  termination donation, the carrier, for a booking whose request holds exactly the termination lovelace and declares the minimum tip (`termination_donation_matches_economic`).
- **The key is terminal for good.** A terminating fold that is a step of the public
  registry's history makes the key terminal (`termination_fold_makes_key_terminal`);
  no later transaction, whatever it is, makes it anything else or mints its
  active token (`terminal_key_permanent`). A termination booking of a terminal
  key is refused, because no unspent output holds its active token
  (`termination_booking_refused_for_terminal_key`), and a fold registering it
  again is refused, because the registry's insertion requires an unknown key
  and mints no active token for a terminal one
  (`registration_fold_refused_for_terminal_key`).

```mermaid
stateDiagram-v2
  [*] --> Unknown
  Unknown --> Active: registration fold
  Active --> Active: conviction leaves the convicted output, booking places the request
  Active --> Terminal: terminating fold burns the active token
  Terminal --> Terminal: every later transaction, no active token minted
```

The registry key stays active from the conviction through the booking: the
convicted checkpoint's output and then the request hold its one active token. Only the
terminating fold makes it terminal.

Two approvals that are the same token name the same deployment, registry seed,
AID, holding address, initial datum hash and deposit, under the finite encoding
and collision-freedom premises of the identity bytes (`approval_binds`). The
network is not in any approval: a Plutus address carries no network
identifier. It is fixed by the chain the transaction runs on, where the ledger
refuses outputs naming another network and the registry seed exists on one
chain only (`approval_ignores_network`); this is a declared boundary of the
model. The request lovelace and the return's refund are the economic model's
declared contents and refund floor when the economic tip is the minimum tip and
the carrier is the deposit (`request_matches_economic`,
`carrier_floor_matches_economic`); the economic model stays the authority for
the registry, custody and termination theorems above.

`lean/application-vectors.json`, printed by `lean/ApplicationDriver.lean`,
gives the approval bytes, the configuration record with its checkpoint
validator credential, and accepted and refused configuration creations,
bookings, folds, returns, termination spends and spends of a delivered
checkpoint for the on-chain approval and checkpoint creation
([#348](https://github.com/lambdasistemi/cardano-keri/issues/348)). For making
a convicted checkpoint's key terminal
([#350](https://github.com/lambdasistemi/cardano-keri/issues/350)) it adds the
termination approval bytes, accepted and refused termination bookings and
terminating folds, and the checkpoint validator's release verdicts. The
request and configuration datums' own byte layouts are not fixed by these
vectors.

### Following the spent checkpoint back to its writer

A termination booker names a convicted checkpoint input and places a request at
a particular output index. An observer can follow both references in the same
transaction. The application reads the identifier, epoch and native sequence
from that convicted input. Given the public registry history, the observed
history of its active token and the ledger's input and output assignments,
the receipt identifies the checkpoint spend that produced the input. The live
checkpoint consumed by that spend had an authenticated writer at exactly that
epoch and sequence. This is the claim of `booking_receipt_provenance`.

In the Lean example, identifier 11 rotates to epoch 1, sequence 1. Its
conviction creates output 0 of transaction 105. Transaction 200 spends that
output and places the termination request at index 0. Choosing the registration
output, the rotation output or a different request reference loses the
correspondence. The economic entry records output 105#0, identifier 11,
epoch 1 and sequence 1 (`economic_entry_for_rotated_checkpoint`).
Transaction 105 mints the enforcement and entitlement attestations for the
checkpoint it spends at 103#0. Both tokens leave in ordinary change at
105#2. Transaction 200 reads the convicted checkpoint at 105#0. These are
observed transactions in the Lean history.
Lean refuses conviction at inception. Validator evidence for this refusal
remains outstanding.

## Executable evidence and limits

The [Registry simulator](../simulator/registry/index.html) replays complete
wire-v3 transactions, including refusals and economic boundaries. The
[Checkpoint simulator](../simulator/index.html) has local lifecycle stories and
a separate associated-system player. The canonical reader stories are
`simulator/M1-STORIES.md` and `simulator/REGISTRY-STORIES.md`.

The Lean build, exact contract checks, compiled axiom inventory, finite model
mutations, fresh corpus replay and browser/CLI checks cover separate evidence
classes. Their source bindings are recorded with the candidate. Finite examples
are not the universal proofs; checker mutations are not model mutations.

The model does not establish production transaction construction, submission,
rollback handling, live-chain availability or cryptographic codec correctness.
Broader application request recovery remains in
[request lifecycle](https://github.com/lambdasistemi/cardano-keri/issues/468).
Those obligations require their own model correspondence and both implementation
test layers before production acceptance.
