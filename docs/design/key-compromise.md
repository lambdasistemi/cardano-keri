# Compromise of the current keys

This page answers one question: an attacker holds the identity's **current**
KERI signing keys — not the pre-rotated successor keys — what can they do, on
Cardano and off it, and what does the owner do about it?

It is the counterpart to [Pre-rotation](aid-model.md#pre-rotation). Pre-rotation
is what stops the attacker from taking the identity *forward*. It is not what
stops them from using it *now*.

!!! abstract "Where this page stands"
    Sections marked **version 1** describe the programs published on preprod in
    July 2026, whose validators are no longer in the source tree. In the release
    there is no close, so the current keys alone cannot end a checkpoint.
    The **poison**, the owner's own lock on the checkpoint, is in the
    [model](../architecture/follow-one-identity.md) only: no validator of the release
    implements it.

## What the stolen current keys authorize

```mermaid
sequenceDiagram
    participant T as Thief with the current keys
    participant O as Owner with the next keys
    participant C as Checkpoint in the release
    T->>C: Spend authority read from the checkpoint by a consumer
    T--xC: Close the checkpoint: there is no close in the release
    T--xC: Advance: refused, the next keys are not the thief's
    O->>C: Witnessed rotation to the pre-rotated keys
    C-->>T: The stolen keys are no longer current
```


| Surface (earlier deployed design) | Attacker can | Attacker cannot |
|---|---|---|
| KERI KEL | Sign an interaction (`ixn`) event and whatever seals it anchors | Rotate — the `n` commitment names successor keys they do not hold |
| Cardano checkpoint | Authorize `Close`: burn the token and send the whole escrow to an address of their choice | Advance the checkpoint — an Advance is a rotation, and the dual threshold rejects them |
| A consuming application | Satisfy any authorization the application resolves against the ACTIVE checkpoint's current weighted key state | Change which keys the checkpoint publishes |

!!! success "Under the accepted design, the `Close` row goes empty"
    There is no close: the design has no owner exit, no parking and no
    revival, so the current keys cannot end the identity. A duplicity proof, revealed under a commitment opened beforehand, leaves
  the checkpoint convicted; the registry fold of its termination makes the key terminal. Deposit is the unfreeze. That intent is signed by the
    keys of the epoch the rotation opens. A thief
    holding only the current keys is left with exactly one Cardano
    move — the poison — and that is the owner's instrument, not hers.

The last row is the one that matters most and is easiest to miss. An
application built on [Value authorization](../architecture/value-auth.md) asks
*"do the current controllers of this AID authorize this operation?"*. Stolen
current keys answer that question correctly. **No KERI event is involved, and
none is needed.**

## An interaction event is an off-chain instrument

An `ixn` changes no key state. Its entire power is what it *anchors* — seals
pointing at TEL events (ACDC issuance and revocation), delegation approvals.
A thief who publishes an `ixn` is issuing or revoking credentials under the
victim's identifier. That harm lands in the credential graph, not on Cardano.

**V1 cardano-keri does not project `ixn` events at all.** Register admits only
`icp`; Advance admits only `rot`; the event decoder rejects every other type.
This is a stated scope decision, not an oversight — see
[#115](https://github.com/lambdasistemi/cardano-keri/issues/115): *an advance
is a rotation by definition; non-establishment events never touch the
checkpoint.* When a credential sealed in an `ixn` is verified on Cardano, the
`ixn` is presented as evidence in that transaction and checked against the
checkpoint's [key-state history](credential-verification.md#the-seal-walk); it
is never stored.

Two consequences follow, and they point in opposite directions:

- A thief's `ixn` **cannot** advance, arm, freeze, or convict a checkpoint. It
  is invisible to the chain.
- Publishing an `ixn` is therefore **neither necessary nor helpful** for
  on-chain theft. On-chain exposure comes from key-state authority, above. The
  `ixn` is the off-chain instrument and the stolen keys are the on-chain one.

An identity whose Cardano checkpoint is perfectly current can still be having
credentials issued under it by a thief, because that traffic never reaches
Cardano in V1.

## Why we do not replicate first-seen

A KERI witness applies **first-seen** ([first-seen policy](https://trustoverip.github.io/kswg-keri-specification/#first-seen-policy)): it accepts the first event it sees at a
sequence number and refuses conflicting ones. So if the thief's `ixn` reaches
the witness threshold before the owner's honest `ixn` at the same sequence, the
thief's event *is* the event. A served KEL is one linear branch, and the
conflict is not in it. The victim's evidence may never reach a watcher at all.

First-seen is **each observer's own acceptance order**
([first-seen policy](https://trustoverip.github.io/kswg-keri-specification/#first-seen-policy)): a witness keeps the first version
it receipted, and so does every watcher, including ours. It is not in the
events, not in any proof, and not on Cardano. What the chain cannot do is
reconstruct *another* observer's private order or substitute for it. What our
own observation service still owes, whatever the chain does, is a defined
acceptance order and a retained history of what it accepted first. Two rules
follow, and they hold in both the shipped design and the accepted design:

- For rules **derivable from event content** — superseding, next-key commitment
  validity, thresholds — the projection must match `keripy`. The unchecked
  link to the immediately preceding event is an exception to that admission rule.
- Where KERI could only settle a contest by one observer's first-seen order,
  the chain **abstains**. Cardano's settlement slot is evidence, never a verdict.
  Resolving by slot would make the chain the authority, and would diverge from
  KERI exactly whenever the thief reached the witnesses first and the victim
  reached the chain first.

What the chain adds is not a better tie-break. It is a **censorship-resistant
publication path** for what witnesses would otherwise suppress.

!!! warning "The multi-branch record is retired"
    An earlier design answered this with a record tree that kept every event by
    location plus SAID, so rival events at one sequence coexisted, plus a
    cursor over it and a permanent `ever_duplicitous` fact. That design is
    **gone**, and its removal is the point of the accepted design: a record you
    cannot prove complete needs someone to assert completeness, and that
    someone is an oracle. The checkpoint has no evidence set, so there is no
    on-chain record to prove complete. That removes a data structure, not the
    observation, availability and freshness assumptions: those live with the
    observer, not the datum.

    What replaces it here is narrower and buildable: the **poison**, below, for
    what the owner can declare, and the **conviction**, for what anyone can
    prove. The retired shape is not described further here.

One honest limit applies to both KERI and Cardano: **the victim's own event is
what makes the fork visible.** Until the owner publishes a competing event, the
thief's branch is cryptographically indistinguishable from the controller's.
Neither system detects a thief who is alone on the history.

## The unchecked link to the previous event

Cardano does not check a rotation’s link to its immediately previous event. This applies both when a rotation advances the checkpoint and when a rival rotation is presented for conviction. A rotation signs the digest of its claimed predecessor, which may be an interaction event between two rotations. The checkpoint checks the pre-committed keys, the signing thresholds and the required witness receipts.

An honest witness running keripy checks the link against its own log before signing a receipt. If the witness threshold is zero, or a colluding quorum supplies the receipts, that assurance is absent. A holder of the pre-committed keys who meets the signing thresholds is the party of concern in that case. **This may be a vulnerability.** Its consequences have not been analysed far enough to say what it allows.

A reader of the chain cannot conclude that the installed rotation belongs to a well-formed key event log or which interaction events it ratifies. Two possibilities remain open for future work. A submitter could present proof of the intervening links with the rotation. A zero-knowledge proof of the same chain using Groth16 circuits is another possibility, beyond current reach. Neither approach has been adopted.

An offline measurement used a two-key rotation and typical interaction events of about 314 bytes. With BLAKE3, one link fit beside the rotation. Checking 100 links was estimated at about 42 ADA across 21 transactions, including the rotation. With the ledger’s builtin BLAKE2b-256, SHA3-256 or SHA2-256, 29 typical links fit beside the same rotation. These estimates combine separately evaluated scripts. Splitting a proof across transactions also requires a way to authenticate each intermediate result. Its implementation and cost were outside the measurement.

## Rotation is the remedy

A rotation **supersedes** an interaction event at the same sequence
([superseding recovery](https://trustoverip.github.io/kswg-keri-specification/#superseding-recovery) and its
[rules at a given sequence number](https://trustoverip.github.io/kswg-keri-specification/#superseding-rules-for-recovery-at-a-given-location-sn-sequence-number)),
because it proves possession of pre-committed keys — strictly stronger evidence than
signing with current keys. Descendants of the superseded event die with it.
The attacker cannot answer: revealing next keys reveals **public** halves, which
permits verification, not production.

The asymmetry is exact and worth stating: a rotation supersedes an interaction,
but a non-delegated rotation **cannot** supersede another rotation. Rotation
beats `ixn`; nothing beats a first-seen rotation.

On Cardano the rotation is an ordinary Advance. It installs the new keys, and
any authorization the thief had bound to the previous checkpoint input becomes
invalid — pending authorization does not silently survive a rotation.

Rotation is **not retroactive**:

- a Cardano transaction that already settled under the older checkpoint (in version 1, the ACTIVE one)
  is not reversed;
- a relying party that already accepted a credential anchored by the superseded
  `ixn` loses it when recovery discards that branch; and
- a poison the owner declared for the stolen epoch is cleared by the rotation,
  because it belonged to the keys the rotation retires. Every poison
  transaction stays on the ledger forever, so the history is the indexer's; the
  chain simply stops asserting a live fact about keys nobody controls any more.

**Operator rule: when in doubt, rotate — never interact.** Rotation supersedes;
interaction contests. A controller who always rotates can never create the
unresolvable case themselves.

## The poison: what the owner does before, and instead of, rotating

Rotation is the remedy, but it takes time to assemble, and sometimes it is not
available at all. The accepted design gives the current keys one power for exactly
those two cases — and only those two.

**What it is.** The owner's current key quorum authorizes it at its own `cur_threshold`; the model does not yet specify the bytes they sign, and no validator implements the poison spend. It is never
witnessed, because it is a Cardano-side declaration and not a projected KERI
event.

**What it does.** One bit in the datum. The checkpoint becomes unconsumable immediately. From a poisoned state a rotation with its evidence clears the poison, a top-up while its mark is clear and a conviction with an eligible commitment remain possible, and a second poison and a freeze are refused; there is no close and no consumer authorization. So the two moves a
current-key thief would otherwise have — using the identity, and cashing it out
— are both gone for every epoch the owner has poisoned.

**Why it needs the threshold.** One stolen member key of a `k`-of-`n` group
cannot poison. In KERI an event signed below threshold is *invalid*, not
duplicitous, and a single compromised member is not compromise of the identity.
A single-key poison would assert more than KERI does, and would hand any one
stolen member key the power to stain the identity and force a rotation.

**Why it is epoch-local.** Any witnessed rotation clears it. That is not a
weakness of the mechanism; it is the projection law. Possession of the next
keys is control by KERI's own rule, and a chain that let a current-key
signature outlive a witnessed rotation would be a second authority over a
KERI-legitimate controller.

### The two cases it serves, and the one it does not

| Case | Does the poison help? |
|---|---|
| Current keys stolen; the owner still holds the next keys | **Yes** — it covers the window between detection and the rotation, which the owner can perform once its witnessed evidence exists |
| Current keys stolen; the next keys are lost | **Yes, permanently** — no rotation will ever come, so the poison never clears. This is the case KERI itself cannot express |
| Next keys stolen too | **No** — the thief's rotation *is* control, and the chain follows KERI. The poison lasts until that rotation and no longer |

The price of the second row is stated rather than hidden: a poisoned identity
whose next keys are lost stays poisoned and unconsumable until it is convicted, its conviction bond (the stake a
duplicity proof would seize) included. The
size of that bond is a deployment parameter and an economic call.

### When the fork is real, not merely suspected

In the model, if two witnessed rotations of different content exist at one sequence, both valid against the same previous commitments and each with the receipts of its own derived witnesses, that is not a suspicion, it is duplicity. Presented against the live checkpoint whose key state they accuse, together with an open commitment that names this identifier, deployment, key state, evidence and payee and is still inside its slot window, the chain can establish the checkpoint’s conviction conditions. The prior-link limit above still applies to both rotations. The checkpoint is then convicted and the commitment's payee takes `D_reg`; the booking of the termination and the fold that consumes its request then make the key terminal. See
[Identity operations](../architecture/identity-ops.md).

The distinction from the poison is exact and worth keeping: a controller
*declaration* is epoch-local, because the controller can be superseded; a conviction cannot, and the consuming fold that follows it makes the key terminal. Reading that
conviction as a KERI verdict depends on the two rotations having valid prior links.

## Related pages

- [AID cryptographic model](aid-model.md) — pre-rotation and event binding
- [Trust model](trust-model.md) — residuals, including current-key theft
- [Value authorization](../architecture/value-auth.md) — what an application
  must check
- [Identity operations](../architecture/identity-ops.md) — close, poison and
  conviction, shipped and designed
