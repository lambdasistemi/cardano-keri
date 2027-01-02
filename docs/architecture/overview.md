# Architecture overview

cardano-keri gives one KERI identity a stable Cardano checkpoint while its keys
rotate. KERI is Key Event Receipt Infrastructure; its **AID** (Autonomic
Identifier) names an identity, and its **KEL** (Key Event Log) is the signed
history of that identity's key events.

Start with [Follow one identity](follow-one-identity.md) to play registration,
rotation, consumer refusal and registry uniqueness before reading the mechanisms
below.

!!! abstract "Where this page stands"
    Sections marked **version 1 (history)** describe the programs published on
    preprod in July 2026, whose validators are no longer in the source tree. The
    rest describes the release and the [model](follow-one-identity.md) it
    follows, and says where the two differ. [What the release does](../what-it-does.md)
    lists its commands and limits.

## The identity plane

Every registered AID owns a sovereign **checkpoint UTxO** (unspent transaction
output) carrying one AID-derived token and an inline datum with its current key
state. Registration must establish both valid initial state and uniqueness;
these are separate guarantees.

### Registration in the release

```mermaid
---
config:
  htmlLabels: false
---
flowchart TD
    ICP["KERI inception<br/>signatures + receipts"]
    BOOK["Booking, by the controller or a benefactor<br/>show the inception evidence<br/>publish the initial datum"]
    REQ["Booked request<br/>approval + initial datum<br/>funding"]
    ROOT["Registry absence proof<br/>no leaf for this AID"]
    FOLD["Registration fold, by anyone<br/>no KERI evidence<br/>insert leaf + deliver checkpoint"]
    LEAF["Registry entry<br/>AID → active token"]
    CK["Unique checkpoint<br/>initial key state + bonds"]
    APP["Consumer validator<br/>checkpoint eligibility<br/>application authorization"]

    ICP -->|"shown once"| BOOK
    BOOK -->|"mints the approval"| REQ
    REQ -->|"read from the chain"| FOLD
    ROOT -->|"absence"| FOLD
    FOLD -->|"inserts"| LEAF
    FOLD -->|"delivers"| CK
    CK -->|"reference input"| APP
```

| Boundary | Guarantee | Enforcement responsibility |
|---|---|---|
| Booking | The key has its inception evidence, and the request publishes the initial checkpoint datum its approval commits, which is exactly the initial state of that key. Booking one identifier twice is allowed. | KERI's application, when it mints the approval: no approval exists without the evidence. |
| First registration | If the AID has never been registered, create its registry entry and checkpoint together. A second booked request of the same AID cannot be folded; from its deadline anyone may return it to its refund address, less the tip. The refund is paid by an output that names the request, as every payment of the machine is (code after issue 757, not release 0.12.0 or an earlier one). Nothing returns it by itself. | The registry verifies absence and insertion and delivers what the approval commits: the address, the datum, the deposit and the new token. The fold reads no inception evidence and needs nothing from the controller; the application spend still enforces the consumption of the approval and the delivery of the committed output. |
| Consumer use | Only an eligible checkpoint may supply keys to the application. | The consumer validates the checkpoint and applies its own authorization rules. A booked request and an active registry leaf alone do not authorize use. |

A folder reads everything it needs from the chain: the holding address, the
initial datum and the deposit are the request's own data. The model states
this for Singular's fold of one request. The controller, who holds the inception event, shows it once, when
booking. **A booking is repeatable; checkpoint uniqueness is enforced by
registry admission.** There is no revival: an identity is alive until its
checkpoint is convicted.
The [registration guarantees](follow-one-identity.md#what-registration-guarantees)
explain the model boundaries and link the playable duplicate-registration case.

### Version 1 (history): evidence flow

Version 1 split out the hash check only. Registration still
receives the full inception evidence and performs the remaining admission
checks; it has no registry absence check.

```mermaid
---
config:
  htmlLabels: false
---
flowchart TD
    KEL["KERI KEL<br/>inception + rotations<br/>witness receipts"]
    PRE["BLAKE3 premint<br/>one-use fact token"]
    TX["Cardano operation tx"]
    CK["Checkpoint UTxO<br/>AID token + key state<br/>value"]
    OBS["Reference observers"]
    APP["Consumer validator"]

    KEL --> PRE
    KEL --> TX
    PRE --> TX
    TX --> CK
    OBS -->|"zero-lovelace withdrawal<br/>in the same tx"| TX
    CK -->|"CIP-31 reference input"| APP
```

In that flow, the parts had deliberately narrow jobs:

- **KERI** produces the identity events, controller signatures, and witness
  receipts.
- **The BLAKE3 premint policy** proves that inception bytes bind to the AID and
  mints a short-lived fact token.
- **The thin checkpoint validator** protects the token, value, exact input, and
  unique successor.
- **Reference observers** validate large KERI evidence through a zero-lovelace
  withdrawal in the same transaction.
- **The checkpoint UTxO** is the current Cardano projection. A rotation spends
  it and creates its next version; no shared root or inclusion proof is needed
  for the key state.

## Stable identity, changing authority

In version 1 the checkpoint token's asset name was derived from the qualified KERI AID; in the release the checkpoint holds the registry's representative asset for the AID. That
policy ID and asset name form the stable Cardano handle. The datum changes as
KERI rotates. In the earlier deployed design it was nine fields of pure key state:

```text
CheckpointDatumV1 {
  cesr_aid
  current controller keys and weighted threshold
  next-key commitments and committed next threshold
  witnesses and toad
  Cardano sequence
  native KERI sequence
}
```

**CESR** is KERI's compact encoding format. `toad` is the threshold of
accountable duplicity: the number of witness receipts required by the event.

An indexer may locate a candidate UTxO by policy and asset name, but it does
not establish authority. A consuming Cardano transaction must revalidate the
exact policy and quantity-one asset, an accepted checkpoint script and version,
the expected AID and a well-formed datum, and its own authorization rule. A
stale index result points to a spent input and fails; an indexer outage can
block discovery, but cannot create false authority.

## How lifecycle state is represented

### Version 1 (history): role addresses

State is carried by the script role address the token sits at, not by a
caller-controlled status field:

| Role | Meaning | Consumer result |
|---|---|---|
| ACTIVE | current checkpoint | may be considered, subject to all other checks |
| ARMED | a later-event challenge is open | reject |
| FROZEN | the delay bond was claimed | reject |

In that design there was no conviction role: conviction burned the AID token and created no successor, so a consumer met the no-candidate case. That follows from the
projection law — the chain never originates identity state, and no key event
says "this AID is dead" for a validator to project.

### In the release: the frozen bit, the age, a claim and the convicted checkpoint

The three roles go. What replaces them is smaller and reads directly off the
checkpoint a consumer already resolves:

| Condition | How it is represented | Consumer result |
|---|---|---|
| poisoned | one bit in the datum, set by the current quorum: the owner's own lock on the checkpoint. In the model only: no validator of the release sets it | reject |
| frozen | the frozen bit in the datum, set by a freeze that paid `B` to the payee it named, cleared by a depositing rotation | reject |
| juvenile | `now − born_at < W` | reject |
| claimed | a datum of its own form, which records a [claim](../what-it-does.md#suspend-a-checkpoint) and its stake | reject the keys |
| suspended | a datum of its own form, after a claim settled | reject |
| checkpoint convicted | a datum of its own; the token stays with the convicted checkpoint until the termination is booked, then with the request until the fold | reject |
| key terminal | made terminal by the matching fold; no output remains | no candidate alone does not tell it from never registered (the reader answers from a complete history) |

Nothing there is a flag a caller can set: the poison and frozen bits and the claimed and suspended forms change only by the validated steps, and the rest are facts about the output and when the checkpoint was born. The holding predicate is: authenticated context, output at the checkpoint credential, exactly one representative asset, a datum that names the expected AID, state live, unfrozen and unpoisoned, in the ordinary form of the datum, which a claimed or suspended checkpoint does not have, and `born_at + W ≤ now`. The payment's own signature is checked separately.

## Uniqueness: the one shared object

In the earlier deployed design there was none. Registration uses no absence proof, so more than one
candidate checkpoint can exist for an AID and a consumer cannot prove
otherwise.

The registry is the one shared structure, and confines it to the
narrowest possible job: a **registry** mapping each AID to
key unknown, key active or key terminal. A registration must prove absence before inserting,
preventing a second first-registration of that AID. A checkpoint keeps
the token and the active key while it is live. A conviction first leaves the checkpoint convicted, and the key stays active; only the
Registry fold of its termination burns the token and makes the key terminal. See
[the registration guarantee](follow-one-identity.md#what-registration-guarantees).
Rotate, poison, freeze, top-up and the steps of a claim leave the key active, and consumers do not
use an active key alone as authority.

It is a registry of 32-byte keys, not a record of events — the record tree and
its cursor are retired. Its mechanics are the MPFS cage — a Merkle Patricia
Forestry store whose every update passes through one validator — made
permissionless:
requests are independent UTxOs that a booker submits (the controller, in the constitution's terms) and anyone in the folder role applies in batches. It is built today in
[singular](https://github.com/lambdasistemi/singular) and runs on a
development network; what is delivered and what remains is on
[where the registry is built](../design/registry-as-mpfs.md#where-the-registry-is-built). A stalled registry delays registrations and
forges nothing.

## Transaction architecture

The checkpoint is intentionally small. In the release the heavy KERI verification runs in minting policies, not in the checkpoint validator: the fact policy and the change policy for an advance or a freeze, and the fact policy and the claim policy for a claim. The checkpoint validator requires the attestation in the same transaction's mint field ([The identities of this generation](registry-identities.md)). In version 1 (history) it ran in operation-specific observer reference scripts:

```mermaid
---
config:
  sequence:
    wrap: true
    width: 180
---
sequenceDiagram
    participant R as Relayer
    participant C as Thin checkpoint
    participant O as Observer<br/>reference script
    participant L as Cardano ledger

    R->>L: transaction + checkpoint input/output
    R->>L: zero-lovelace observer withdrawal + envelope
    L->>C: evaluate state, token, value, observer claim
    L->>O: evaluate KERI evidence against the same transaction
    C-->>L: accept only the exact coupled transition
    O-->>L: accept only valid KERI evidence
    L-->>R: settle or reject atomically
```

The observer families of version 1 were the lifecycle observer for Register,
the advance observer for rotations and ARMED responses, and the enforcement
observer for Freeze.

The scripts are stored in reference-script outputs; copying them inline would
exceed the transaction-size limit. See
[Observer architecture](observer-architecture.md) for the wire shape, the
BLAKE3 fact token, sizes and costs — including the three bytes of headroom of the version 1 `observer_advance` that made every datum decision a measured one.

In the registry's registration flow, as the model states it, the inception
admission is checked when the request is booked. The fold checks no inception
evidence; it still couples registry insertion, the checkpoint mint and the
delivery of what the approval commits. This
changes where registration evidence is checked; it does not remove those checks
or change rotation evidence into inception attestations.
The application mint verifies the inception at the booking, through an attestation minted in the same transaction; the fold consumes the admitted request and reads no inception evidence.

## Permissionless does not mean unauthenticated

In the release, advance and freeze may be submitted by anyone: the evidence they present is public, the key state a rotation installs is the one that evidence establishes, and the submitter names the payee; a rotation carries a deposit only when the owner's new keys have signed its intent. So may the [claim, its refutation, its settlement and the lift](../what-it-does.md#suspend-a-checkpoint); a lift is a rotation whose submitter puts the freeze bond back, with no signature of the owner. A top-up may be submitted by anyone with a clear top-up mark and at least `P`, with no evidence and no payee. A registration is booked by the controller or a benefactor and folded by the registry's folder, a role of Singular's registry that knows nothing of KERI (constitution, principle XII); the model names no signer for either step. In the model a poison needs the current key quorum's authorization (the release has no poison), and a conviction needs a commitment opened beforehand. The submitter cannot change the new keys, thresholds and witnesses: they come from the rotation evidence, which the model takes as a premise and requires only to be for a strictly greater sequence number.

Where authority *is* needed, it is a signature over exactly the thing being
decided. In version 1, close bound the refund address in a message
the current controllers signed; `ckeri` no longer offers that close.

!!! note "In the release"
    There is no owner exit: no close, no parking and no revival; only a
    conviction ends a checkpoint
    ([#493](https://github.com/lambdasistemi/cardano-keri/issues/493)). A
    checkpoint stays until a conviction leaves it convicted, and a claim or a
    suspension does not end it; the fold of its termination makes the key
    terminal. A `deposit` is signed by the keys of
    the epoch the rotation opens, so a relayer landing a public rotation can
    never unfreeze the owner. The refund address is chosen by whoever pays the
    registration and no step ever changes it. In the
    [model](follow-one-identity.md) the current keys keep one Cardano power,
    the poison, which no validator of the release implements.

## Current boundary and future planes

The release runs on a local test chain. Two parts have a record on the preprod
test network, made with earlier builds: the registration of events over 1,024
bytes, including the GLEIF Root inception, and a registration, an advance and a
freshness attestation. It does **not** show the model's whole machine on a
public network (there is no poison spend, and no command builds the freeze, the
top-up, the conviction or the termination; the claim, its settlement and its
refutation by an earlier rotation have commands only [in a later
release](../user/suspend.md) *(from the next release)*), a production
deployment or mainnet service, a vLEI credential-chain verifier, a credential
revocation mirror, or a wallet-to-Cardano authorization product.

The credential verifier, revocation state, value-cage authorization and wallet
integration remain later layers. They consume the checkpoint as a reference
input; they are not part of the identity story itself.

## Related pages

- [What the release does](../what-it-does.md) — the release, its commands and limits.
- [Roadmap](../roadmap.md) — what is planned.
- [Identity operations](identity-ops.md) — exact operation behavior, in the
  release and in version 1.
- [Observer architecture](observer-architecture.md) — version 1 (history):
  reference-script composition and measured budgets.
- [Trust model](../design/trust-model.md) — guarantees, assumptions, and
  fail-closed boundaries.
