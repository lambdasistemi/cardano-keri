# Why Cardano — and how this differs from KEL rooting

Publishing KERI key events on Cardano is not new. A **backer** — a KERI witness
that also writes to a ledger — has been doing it for some time, and it works.
So the first question anyone familiar with the space asks is a fair one:

> Isn't rooting KELs on Cardano already done? What is this?

Both things put KERI data on Cardano. They answer different questions, and only
one of them needs a blockchain at all.

!!! abstract "Where this page stands"
    The comparison with anchoring is about what the release does: its
    validators verify KERI cryptography ([What the release does](what-it-does.md)). The list of what a checkpoint
    buys under **leg 1** describes the [accepted design](architecture/follow-one-identity.md)
    — the Lean machine proved in September 2026 — and says so item by item.

## What rooting does

A backer takes a key event, verifies it off-chain in its own process, and
submits a Cardano transaction carrying the **full serialized event as
transaction metadata** (metadatum label `13456`). The transaction is an
ordinary self-payment signed by the backer's own payment key.

What the chain contributes is real and worth having:

- **availability** — the complete log is recoverable from public chain data;
- **immutability** — nobody can retract a published event; and
- **global ordering** — every event carries a settled position in time.

What the chain does *not* do is check any of it. It never replays the
controller's signatures, the witness receipts, or the pre-rotation commitment.
To the ledger the event is opaque bytes. Two consequences follow, and they are
structural rather than fixable:

!!! warning "What an anchor cannot express"
    **A script cannot read it.** Metadata is unreachable from a Plutus
    validator, so no Cardano transaction can be made to succeed or fail based
    on an AID's current keys.

    **There is no wrong anchor.** Metadata cannot be rejected. Two
    contradictory events can both be anchored and the ledger holds no opinion
    about the conflict. Nor can it show that a backer *should* have published
    something and did not — omission is invisible on-chain.

And the writer is chosen, not open: a backer only serves AIDs whose key log
designates it. So the anchor means *"a party the controller picked asserts this
event is valid."* Its honesty and its liveness are assumptions you carry.

The detailed comparison, with source references, is in
[Anchor versus verify](architecture/amaru-integration.md#anchor-versus-verify-the-decisive-difference).

## What the checkpoint does

cardano-keri does the KERI cryptography **inside the validator**. Aiken code
replays the controller signatures against both thresholds, checks the required
witness receipts, and checks the pre-rotation binding — and only if all of that
holds may the identity's [checkpoint UTxO](architecture/observer-architecture.md)
advance to its successor. The resulting key state lives in an inline datum that
any contract can read as a CIP-31 reference input.

That buys two distinct properties, with very different maturities. They are
worth separating, because the first is available today and the second is not.

---

## Leg 1 — trust without an intermediary

This is the property most people miss, and it does not require anyone to build
a credential layer or a wallet bridge first.

Every move in the lifecycle may be submitted by anyone, and the submitter
**cannot choose the keys**. "Anyone" does not mean "anyone may choose the next
state"; it means anyone may pay the fee to relay public evidence, and the
evidence decides which keys the checkpoint holds next. What a submitter does
choose is money: who receives a premium or a freeze bond, and, for whoever pays
a registration, its refund address and its pool. Registration, rotation, the poison
declaration (the owner's own lock on the checkpoint), the freeze, the top-up,
the claim and its settlement, and the conviction
are each open to any submitter, and in each case the evidence decides the
key state — not the relayer, and not any operator. If one relayer refuses,
anyone else may.

### What that is worth, item by item

Each line below is a property of the [accepted design](architecture/follow-one-identity.md),
stated in `lean/CardanoKeri/Checkpoint.lean`. The present validators enforce them,
with two differences: no validator has the poison, and a conviction is judged by
another rule than the model's
([issue 573](https://github.com/lambdasistemi/cardano-keri/issues/573)). A
registry deployed from the contracts of releases 0.10.0 to 0.15.0, without
[issue 997](https://github.com/lambdasistemi/cardano-keri/issues/997), differs in
a third: it refutes a claim only with the claimed rotation or an earlier one,
where the model takes any rotation the registry would accept without the claim.

- **A key compromise is visible.** The owner's current keys can sign one short
  declaration — the **poison** — and every consumer stops trusting the epoch
  immediately, before the rotation is ready. There is nobody to ask and nobody
  to convince. It covers the two cases KERI itself cannot signal: the window
  between noticing a theft and rotating, and the loss of the next keys, where
  no rotation will ever come.
- **Proven duplicity is permanent.** Two different valid witnessed rotations of
  one identifier at one sequence number, against the same earlier commitments,
  are a KERI verdict, not an opinion, and once the chain accepts the proof it is
  final. A registry with a witness fault bound accepts it only when the earlier
  witnesses signed both. An accepted
  conviction leaves the checkpoint convicted with no way back and pays the
  conviction bond — the stake posted against exactly this proof — to the payee
  of the entitled commitment; the consuming fold that follows makes the
  identity's key terminal. KERI has no event that un-duplicates an identifier,
  so the chain invents no recovery.
- **One incarnation, ever.** The registry holds one leaf per AID and a
  registration must prove absence before it inserts. There is no second
  candidate checkpoint for a consumer to disambiguate, and no stale-key holder
  can mint a rival one.
- **Freshness is visible.** The checkpoint says when it was booked, and its
  output shows what its pool (the owner's advance funds) holds; a consumer refuses
  anything younger than the juvenility window `W`, the age a checkpoint must
  reach before a consumer trusts it; and an identity whose pool has run dry,
  with no claim open or settled on it, can be frozen by a hunter (anyone paid to land rotations, or to freeze a
  checkpoint that can no longer pay for one) rather than quietly drifting
  behind its KEL.
- **It is consumable without an oracle.** The key state is in an inline datum.
  A validator reads it as a reference input and decides for itself. There is
  no service to be up, no writer to be honest, and no completeness claim for
  anyone to assert.
- **Every move of value is fixed in advance.** The premium of a
  rotation goes to the payee its submitter names, the freeze bond to the payee
  of a freeze or to the claimant of a settled claim, and the conviction bond to
  the convictor. What a conviction leaves goes to the refund address chosen by
  whoever paid the registration, and no step changes that address; the stake of
  a claim still open is not part of it and goes back to the claimant. A relayer
  landing the owner's public rotation cannot unfreeze her and takes no more of
  her money than the premium. When that rotation also refutes a claim, the
  relayer takes a share of the claimant's stake too, and the rest goes to the
  treasury.
- **There is no owner exit.** A checkpoint is alive until it is convicted,
  so a thief holding only the current keys cannot erase the identity and
  take the money.

!!! info "This was not the first design"
    An earlier design put a privileged oracle writer in front of a shared
    registry. Adversarial vetting found that such an oracle could **censor**
    rotations and freezes, and that colluding with a stolen key could keep that
    key economically live — *"'cannot forge' holds; 'cannot keep alive' does
    not"* (from the July 2026 review).

    That shared-registry model is retired, and the accepted design keeps it retired
    for a structural reason rather than an economic one: the checkpoint carries
    no evidence set, so there is nothing for anyone to be complete about, and
    the oracle has no job to return to. See
    [value authorization](architecture/value-auth.md).

**Why this matters even with no on-chain value at stake.** A credential meant
to outlive the organisation that issued it cannot rest on that organisation
still running a service. An anchor is exactly as neutral as the backer that
wrote it; a checkpoint's validity was established by consensus and remains
checkable when every party that created it is gone. That is a different kind of
artifact, and it is available without any further layer.

## Leg 2 — value that depends on identity

The second property is composability: because the key state is script-readable,
a validator can require that a spend be authorized by whoever controls a given
AID *right now*, and reject it after a rotation, a poison, or a revocation.
That is the thing an anchor structurally cannot do.

!!! warning "Not available yet"
    Leg 2 needs two layers that are not delivered. The credential verification
    layer is a later milestone (see the [roadmap](roadmap.md)), and the
    **KERI-wallet ↔ Cardano signing bridge** — which lets keys held in a KERI
    wallet authorize a Cardano transaction at all — is on the critical path of
    every application design and is
    [currently nobody's deliverable](design/business-cases/index.md).

    Until that bridge exists, a KERI credential holder cannot spend on Cardano
    even if they want to. Absence of such usage today is a statement about
    missing plumbing, not about missing demand.

## The two legs side by side

| | Rooting / anchoring | cardano-keri checkpoint |
|---|---|---|
| KERI crypto checked by the chain | no — off-chain, in the writer | yes — in the validator |
| What the chain stores | full event bytes as metadata | key state in an inline datum |
| Readable by a Plutus script | no | yes, as a reference input |
| Who may write | a backer the controller designated | anyone; the evidence decides |
| Wrong or missing publication | invisible to the ledger | provable on-chain, and bonded |
| Trust required | the backer is honest and still running | the witness quorum (below) |
| Available | today | leg 1 today; leg 2 needs the bridge |

## What this page does not claim

The permissionless projection removes an intermediary. It does not remove every
assumption, and the [trust model](design/trust-model.md) is explicit about
which remain:

- **Witness quorum.** For an identity with `toad > 0` the system assumes the
  configured witness threshold provides meaningful public acceptance. The
  validator checks the receipts; it cannot make a colluding quorum honest.
- **`toad = 0` identities** carry no witness receipts at all, and any
  application requiring public KERI acceptance must reject them by policy.
- **Service-level censorship.** A relayer can still refuse to serve you. The
  guarantee is that anyone else may relay instead, not that any particular
  party will.
- **Next-key theft is control.** If a thief holds the next keys, her rotation
  is legitimate by KERI's own rule and the chain follows KERI. The poison lasts
  until that rotation and no longer.
- **The tip never moves backward.** The checkpoint cannot roll back, so KERI's
  superseding-recovery rule is not projected in the one scenario that would
  need it. Stated as a limit, not hidden.
- **Settlement evidence is not mainnet.** "Settled" means a transaction reached
  a development network running production transaction limits, or preprod.
  Neither is a mainnet deployment or a production service-level commitment. The
  exact transaction IDs and dates are on the [story ladder](story-ladder.md).

## Where to read next

- [Anchor versus verify](architecture/amaru-integration.md#anchor-versus-verify-the-decisive-difference)
  — the detailed comparison, with references into the backer's source.
- [Identity operations](architecture/identity-ops.md) — who may submit what,
  and what determines each result.
- [Trust model](design/trust-model.md) — the full boundary list.
- [Story ladder](story-ladder.md) — what has actually settled.
- [KERI primer](keri-primer.md) — AIDs, pre-rotation, witnesses and backers.
