# Freshness of a checkpoint

!!! info "Plan"
    This page describes work that cardano-keri 0.7.0 does not do. It is a plan,
    not a description of the released system: see [What 0.7.0 does](../what-it-does.md).
    The design is accepted, stated and proved in Lean. What exists in the repository is the
    [consumer check library](#technical-choices-and-the-consumer-check-library) and the
    [minting policy](#the-minting-policy) with its keripy reply codec, in Haskell and in
    Aiken, and the [transaction builders](#the-transaction-builders-and-the-devnet-journey) with
    an example consumer, run on a local chain, and the [commands](#the-commands-and-the-deployment) that publish the policy, mint, read and burn an attestation through the installed `ckeri`, run on a local chain. Nothing has been run on a public network and no release carries the commands yet. The stories are playable in
    [the freshness simulation](../simulator/freshness/index.html).
    This simulator plays the earlier claim rule: only the first rotation after the checkpoint can be claimed, and a refuted claim pays the whole stake to the refuter. The checkpoint now admits a claim on any later rotation that opens the committed next keys, refutable by an earlier jointly confirmed rotation, and splits a refuted stake: 13.2 ADA to the registry treasury, the rest to the refuter. Tracked in https://github.com/lambdasistemi/cardano-keri/issues/753.
    The model is the library `CardanoKeriFreshness` under
    `lean/CardanoKeri/Freshness/`; its ledger is `lean/FRESHNESS-MUTANTS.md`.
    Evidence and measurements: [#725](https://github.com/lambdasistemi/cardano-keri/issues/725).

A checkpoint on Cardano carries no evidence that it is current. After a
controller rotates away from a key, that key keeps signing under a checkpoint
nobody advanced. This page records how the system protects the party that
consumes a checkpoint, and what it proves.

## The rulings (2026-12-12)

The operator's words are quoted as spoken; the precision that follows each
was added in the same conversation. The later rule for the claim (any later signed rotation, the earlier
refutation, the split stake) is stated in [the claim as the checkpoint enforces it](#the-claim-as-the-checkpoint-enforces-it);
where a paragraph below differs from it, that section governs and the paragraph says so.

**R1. The attack and who it is about.**
> "Our attack is about a controller that doesn't even know that Cardano exists."

A pre-rotation key that leaked can still sign under a checkpoint that was
never advanced past the rotation. A fork (a new event on a stale prefix) is
already stopped by [joint witness confirmation](joint-witness-confirmation.md).
The open case is a genuine but stale checkpoint. "The controller advances the
checkpoint" is not a defence: the controller may not know Cardano exists.

**R2. The defence protects the consumer, who owns the risk.**
> "the line of defense is not defending the controller, but it's defending the consumer of the checkpoint. Those, they have to pay for the attack if they don't require enough freshness at the spending."

> "the responsibility of verifying freshness is on the consumer of the cal, of the checkpoint, and we offer an attestation mechanism or policy for that."

("cal" is KEL.) Freshness is a consumer parameter. The system does not impose
it on any consumer. A consumer that requires none accepts the risk.

**R3. Freshness is attested by a minted token under one policy.**
> "we have to mint an attestation and then make sure that the policy is the one that the consumer hard code into the consuming application."

> "That's how the controller is going to reuse it."

One attestation policy serves all consumers. It verifies witness-signed, dated
key-state replies (keripy `rpy`, route `/ksn/<witness>`: fields `dt`, `s`,
`d`, `k`, `n`, `ee`, `b`, `bt`) once, at mint. The attestation records the
number of distinct witnesses verified; each consumer checks that count against
its own minimum and the age against its own maximum. A controller mints once
and reuses the attestation with every consumer, read as a reference input,
while it is young enough for that consumer. The mint has a finite upper
validity bound so no reply is dated in the future; the attested time is the
oldest `dt`. The token name is `blake2b_256` of the attested facts: only the
policy can mint that name, so no lock is needed, and the holder burns it. A
datum cannot carry the attestation, because the holder could re-output the
token with another datum.

**R4. Witnesses may be private for a willing controller.**
> "this is kind of critical when it comes to thinking about witness as a business, because now there is no risk of being exposed on the internet, or it's not a requirement."

A willing controller's agent always reaches its own witnesses, so it can
supply the replies. The consumer never contacts a witness; it verifies
signatures against witness keys the checkpoint already holds.

**R5. Two ways to consume a checkpoint.**
> "I think I love the formulation."

1. **As keys:** the consumer accepts a signature by the checkpoint's current
   keys (a spend). Staleness is dangerous: a leaked old key signs. Freshness
   is compared against the latest establishment event. The controller
   supplies the replies; its witnesses may be private.
2. **As anchors:** the consumer accepts content sealed in the KEL (TEL
   events, delegations). Staleness only delays or withholds.

**R6. A stale authority KEL never makes anything spendable.**
> "stale authority cals are never a problem in terms of spendability. They are a problem because they stop spendability too much."

> "there is no question, because tel is a cal consumer, so it stands exactly behind the stale cal can endanger signing and drag or starve as an anchor."

An authority's keys never sign a spend; anything it does is a KEL event, and a
new event on a stale prefix is a fork, stopped by witnesses. As an anchor a
stale KEL can only drag (delay) or starve (withhold). TEL freshness
([#398](https://github.com/lambdasistemi/cardano-keri/issues/398)) stands
behind KEL freshness because every TEL event is anchored in the KEL.

**R7. Unwilling entities need public witnesses.**
> "spending the content of the checkpoint for an unwilling entity is subject to the witnesses being public."

> "If the witnesses go private, staleness depends on the agent being honest, which has no proofs."

> "it's in the interest of the benefactor that witnesses are public. There's no point in paying for a cal with private witnesses."

For an unwilling entity (GLEIF is the archetype: it publishes and never acts
for Cardano), a third party, a hunter
([#718](https://github.com/lambdasistemi/cardano-keri/issues/718)) or the
consumer, must obtain the replies and the newer events. With private witnesses
the only source is the controller's agent, which can serve a KEL prefix and
withhold the rest with no proof of completeness: the drag becomes unbounded
and undetectable, so a withheld revocation keeps a revoked credential passing.
Witness publicity is an off-chain fact the chain cannot check and that can
change after registration; the benefactor checks it before paying. For an
anchor consumer the attestation must name the latest event of any kind (`s`,
`d`), not only the latest establishment event: an interaction event anchoring
a revocation leaves keys unchanged.

**R8. Prove it.**
> "if your goal is to prove that you are playing safe with unwilling entities, it's better we flesh it out."

**R9. The attestation binds the checkpoint: it attests only that the checkpoint is right.**
> "Shouldn't we just attest that it is right?" — "Yes, proving that it is wrong, it is giving the impression that the controller is just stupid."

The attestation policy reads the checkpoint (as a reference input) at mint and
mints only when the witness replies equal the checkpoint's state. The token
says: this checkpoint, at this state, was current at time T according to N
witnesses. No token is ever minted for a state the checkpoint does not hold.
The name still hashes the state, so an advance after the mint makes the
attestation stop matching.

**R10. No minimum in the policy; the attestation carries its count.**
> "the requirements is obviously of the consumer. The consumer can also unlock money without any proof, so there's no point in setting a level up front when they can require more. … if I mint an attestation of a freshness for a checkpoint, and I want to publish it so that it stays for anyone to consume it without reminting, then I have to specify in the hash how many witnesses have been checked."

The policy sets no floor on the number of witnesses. The count of distinct
witnesses verified is part of the hashed facts, so one published attestation
serves every consumer, each applying its own minimum. A witness that is honest
but never saw the latest establishment event is ordinary KERI behaviour (an
event is accepted once `bt` of `N` witnesses receipt it): the model represents
it, and the guarantee is stated for a consumer whose minimum exceeds the
witnesses that may lag plus the compromised ones.

**R11. Conviction for a checkpoint superseded by an authentic rotation.**
> "Isn't this the stupidity of [KERI]?" … "The question would be, can we convict it for this? If we can convict it, we are fine." … "And the reason we convict is that we cannot prove that the old keys has not been stolen." … "Yeah, I like it. Push it."

Joint witness confirmation (principle XIV) stays; it is what makes the
checkpoint's roster the genuine one, which freshness assumes (without it a fork
from a leaked historical key names attacker witnesses, and they sign fresh
replies for the fork). Its cost is a genuine rotation that lacks the outgoing
quorum (for example a full witness handover): the registry can never advance
past it, and witnesses cut by it stay honest and stale, confirming the retired
keys. New ground for conviction: anyone presents the rotation event following
the checkpoint's establishment event, signed by the keys whose digest the
checkpoint commits as next. Only the controller can produce it; it proves the
checkpoint's keys are retired, joint or not. The checkpoint is convicted as
superseded and every consumer refuses it, as keys and as anchors. An identity
whose rotation is ineligible goes from stale to dead in that registry. (Refined below: the
checkpoint is suspended, not convicted, and the suspension can be lifted.)

**R12. The superseded conviction is a bonded claim that can be refuted.**
> "The goal is discovering a valid conviction, so that a [KEL] that cannot proceed on Cardano is always convictable." … "providing less witnesses. So, proving that the rotation is not joint. That's always possible, which means that this is adversarial, and so if it's proven false, the hunter has to be slashed alive."

> "So the hunter will bet that this is a valid conviction, and the other hunters will try to get that bet by proving him wrong."

The ground is a rotation after the checkpoint, signed by the committed next
keys, so every KEL that cannot proceed is convictable. Presenting it claims
the rotation is not jointly confirmed; the chain cannot check that claim,
because the convictor chooses which receipts to show. So the claim is bonded
and refutable: the claimant commits the evidence with a stake; before it
settles anyone refutes it by showing the outgoing-quorum receipts over that same
rotation (equivalently, by advancing the checkpoint to it), or by presenting an
earlier jointly confirmed rotation. A refuted claim fails and its stake is split
between the registry's treasury and the refuter. An unrefuted one settles and
the checkpoint is suspended, not dead (see the ruling on suspension below). The
stake, the window and the split are given at [release values](#the-suspension-claim-at-release-values).

**R13. Consumers refuse the checkpoint's keys from the moment the rotation is shown.**
> "Should consumers refuse the checkpoint's keys from the moment the rotation is shown, instead of waiting for the bet to settle?" — "Yes, I think that's correct."

The rotation signed by the committed next keys proves the checkpoint's keys are
retired, joint or not; only the claim "not joint" is a bet. From the commitment
of that evidence on chain, the checkpoint is refused as keys. The bet decides
only the ending: a refutation (an advance to the rotation, or an earlier jointly
confirmed rotation; the claimant's stake split) or a suspension (unrefuted).

**R14. A false conviction must be unbearably expensive.**
> "trying to convict with a subset of the receipts has to be only unbearable expensive, both from the perspective of how much money you're going to lose, and both from the fact that it's virtually impossible to eclipse the missing receipts."

Two parameters carry it. The bond is large enough that losing it outweighs what
a false conviction can gain. The maturation window is long enough that
silencing every source of the missing receipts (all public witnesses, or the
controller's own refutation submitted on chain) for its whole length is
practically impossible. Since consumers refuse the keys from the moment the
rotation is shown, the checkpoint is refused from the commitment on, so a long window costs no safety; it only delays the ending.

**R15. Rollback is always possible; it costs a new deposit.**
> "Rollback is always possible. I mean, as long as the receipts exist, it should be possible. The point is that this is a costly rollback because you have to set up the bond again because it's gone."

A settled superseded conviction is not terminal (this corrects "dead" in the ruling on the bonded claim).
Whenever the outgoing-quorum receipts over the rotation are presented, before
or after settlement, the checkpoint follows the rotation. Before settlement
this is the refutation of the bonded claim (the claimant's stake is split between the treasury and the refuter). After
settlement the conviction has already paid out and stays paid; reviving the
checkpoint requires posting its freeze bond again. This keeps principle XIV's
"Later evidence may complete a missing quorum". A false claim that nobody refutes before it
settles is therefore profitable for the claimant: refutation stays possible
until the settlement transaction, not only inside the window. The window and the
bond of the previous ruling are what bound that.

**R16. It is a suspension, not a conviction.**
> "in some sense, it's not a conviction. We have to call it another way, because the end point, the checkpoint … doesn't get burnt into the registry. So it's a different, it's a suspension really."

The mechanism ruled above, from the superseded rotation to the rollback, is
named suspension; "conviction" stays reserved for
proven duplicity (final, the checkpoint retired from the registry). A suspended
checkpoint is not burnt and stays in the registry: it is refused as keys from
the commitment of the evidence; after the window unrefuted, the suspender
is paid and the checkpoint stays suspended without its bond; presenting the
outgoing-quorum receipts lifts the suspension at any time.

**R17. The suspension uses the freeze bond.**
> "So it will use the freeze bond." … "or it simply is another state."

The suspension's payout to the suspender is the freeze bond `B`, and lifting it
re-posts `B`, as a rotation clears a freeze today. It differs from the freeze:
its evidence is the rotation signed by the committed next keys, the suspender
stakes its own bond, and `B` is paid only at a settlement, which can be
submitted once the window has elapsed and only if no refutation came first. It
is its own state of the checkpoint, sharing only `B` with the freeze. The
checkpoint deposit `D` is not touched by a suspension.

**R18. The suspension is part of the checkpoint, in Lean and on chain.**
> "we need to fix the on-chain code again, because this is part of the economic system and it has to be described on the lean level and reflected on-chain. Even if there is a risk for the hunter to lose money when they declare some falsity, it has to be stored in the checkpoint, and that's it."

The suspension is a state of the checkpoint machine and of the checkpoint
validator. The suspender's stake is held in the checkpoint output while the claim is
open, next to the deposit and the freeze bond; a refutation splits it between the
registry's treasury and the refuter, settlement returns it to the suspender
with `B`. The checkpoint machine, the validators and the builders implement it;
[the claim as the checkpoint enforces it](#the-claim-as-the-checkpoint-enforces-it)
states the rule they follow.

**R19. Rotation delay is accepted; a forged suspension must never settle.**
> "Delays in the effect of a rotation are expected anyway. What really counts is that attacker forged suspension doesn't end up in conviction if it is unprovable."

The keys guarantee is the one stated: the signing key was current within the
consumer's maximum age, or the rotation retiring it still lacked the outgoing
quorum at the consumer's cutoff. The residual is the propagation delay of a
rotation, inside the consumer's maximum age: a rotation still short of its
quorum is covered only once someone commits it as evidence. The guarantee that
counts is the soundness of the suspension: no claim opens without a rotation
signed by the keys the checkpoint commits as next; a claim against a jointly
confirmed rotation is refutable, and a refutation that carries the receipts,
submitted before settlement, defeats it; the suspension settles only when no refutation came before
settlement; late receipts lift it even after settlement.

## The claim as the checkpoint enforces it

A controller rotates twice and reuses the same next keys. Someone presents the
second rotation, signed by those keys, and funds a claim on it straight from the
checkpoint. The chain checks only what it can read, so the claim opens. The first
rotation, which has all its receipts, then refutes it and the checkpoint moves to the
first rotation. The rules, in the order a reader meets them:

- **What opens a claim.** The checkpoint must be ordinary: not frozen, not
  suspended and with no claim open. The claimed rotation must lie after the
  checkpoint, be signed, and open the keys the checkpoint commits as next. The
  chain does not check that the claimed rotation is the next establishment event: any
  later rotation of that kind can be claimed. A claim posts a stake of 22 ADA.
- **Who does what.** Anyone may present a signed rotation and fund the stake; only a
  holder of the committed next keys can produce such a rotation, so only they can
  start a claim in the first place.
- **Two ways out.** The claimed rotation itself refutes the claim when it is presented
  with its matching digest and joint confirmation (the receipts the registry requires of
  the outgoing witnesses and of the incoming ones), or an advance to it does the same.
  An earlier rotation also refutes it: strictly after the checkpoint, strictly before the claimed
  rotation, separately jointly confirmed, signed, and opening the committed next keys. The
  checkpoint then advances to that earlier rotation. In the reused-keys case the claimed
  rotation may not be followable from the checkpoint at all, so only the earlier one can
  refute.
- **What refutes nothing.** A rotation at or below the checkpoint; a rotation at the
  claimed sequence number but with another digest, which is a sibling of the claimed event
  and a question for the duplicity path; a rotation at or above the claimed number presented as
  an earlier refutation; an advance to a target past the claimed rotation while the claim is open.
- **The split.** Whoever refutes, the registry donates 13.2 ADA of the stake to its
  treasury through the ledger's treasury donation, and the refuter takes the rest
  (8.8 ADA), with the premium when the pool covers it. A claimant who refutes its own
  claim recovers 8.8 ADA plus any premium earned, which is 13.2 ADA less than an
  ordinary advance would have left it.
- **Settlement and lift.** An unrefuted claim does not settle by itself: once the
  seven days have elapsed anyone may submit the settlement transaction, which suspends
  the checkpoint on the claimed rotation and pays the freeze bond and the stake to the
  suspender. Only the settled rotation, with its outgoing-quorum receipts, lifts the
  suspension, and the lifter posts the freeze bond again. Receipts or an earlier
  rotation shown after the settlement do not undo it.
- **Duplicity.** A claim shields nothing: a duplicity conviction submitted while a
  claim is open convicts as it would without the claim and returns the stake to the
  suspender.

## The machine## The machine

One identifier in one registry. The state holds the controller's log (each
event with the instant it was made and the witnesses that receipted it), how
much of the log each witness has, the position of the checkpoint, whether
the controller acts for Cardano, whether its witnesses are public, the prefix
its agent serves, the keys the attacker holds, the replies each party holds,
the minted tokens and every consumer's acceptances.

| Action | Who | Guard (refusal) | Effect |
|---|---|---|---|
| `rotate`, `interact` | controller, off chain | fresh digest; distinct receipts, at least `bt` of the roster that accepts the event (the new one for a rotation, which also admits receipts from the outgoing roster) | an event at a new instant; a rotation installs the pre-rotated key; the receipting witnesses now have the log up to it |
| `serve` | controller's agent | within the log | outsiders can obtain that prefix |
| `setPublic` | witnesses | — | publicity changes, logged with its instant |
| `receipt` | witnesses | the event exists; distinct new receipts from the roster that may receipt it | late receipts, dated now; the witnesses now have the log up to that event |
| `leak`, `compromise` | attacker | a key of the log | the attacker holds it |
| `query` | any party | a witness that has receipted some event; a willing controller always, a third party only while public | a reply dated now, reporting the log up to the last event that witness receipted |
| `forge` | attacker | a compromised witness | any reply |
| `advance` | any party | a later establishment event the party can obtain, every establishment event on the way carrying the outgoing quorum of the roster before it (principle XIV) | the checkpoint moves; with a claim open, an advance is accepted only to the claimed rotation, with its digest, and that refutes the claim: the stake is split between the treasury and the advancing party|
| `suspend` | any party that presents a signed rotation and funds the stake | the checkpoint is ordinary (no claim open, not frozen, not suspended); a later rotation, signed by the committed next keys, which only a holder of those keys can produce (no check that it is the next establishment event) | a claim, with the registry's stake of 22 ADA, opened now; the stake is held in the checkpoint |
| `refute` | any party | an open claim, until it settles; the presented rotation is the claimed one, with its digest, jointly confirmed | the checkpoint advances to the rotation; the claim is gone; of its stake 13.2 ADA is donated to the treasury and the rest goes to the refuter |
| `refuteEarlier` | any party | an open claim, until it settles; a rotation strictly after the checkpoint and strictly before the claimed number, signed by the committed next keys, separately jointly confirmed; a sibling at the claimed number or a rotation past it is refused | the checkpoint advances to that rotation; the claim is gone; the stake is split as in `refute` |
| `settle` | any party, as a transaction | an open claim whose window (seven days) has elapsed and which nobody refuted; it is never automatic | the checkpoint is suspended on the claimed rotation; the freeze bond `B` and the stake are paid to the suspender |
| `lift` | any party | suspended; the settled rotation, shown with its outgoing-quorum receipts (an earlier rotation does not lift) | the checkpoint follows the settled rotation and is no longer suspended; the lifter posts the freeze bond `B` again |
| `mint` | any party | reads the checkpoint; held replies from distinct witnesses of the checkpoint's list, agreeing, naming the checkpoint's establishment event, its witness list and threshold, none dated after the upper bound | a token: `s`, `d`, `ee`, `k`, `n`, oldest date, count |
| `burn` | the holder | holds it | the token is gone |
| `spend` | a signer | not suspended; no claim open; can sign; the checkpoint's key; the consumer's freshness | an acceptance |
| `consume` | a presenter | not suspended; the events up to `view`, none signed by later keys, obtainable; the query holds; the consumer's freshness, comparing the latest event when the consumer asks for it | an acceptance |

What a suspension claim does to the checkpoint:

```mermaid
stateDiagram-v2
    direction LR
    Following: Following the log<br/>keys and anchors accepted, subject to each consumer's freshness
    Claimed: Claim open<br/>keys refused, anchors accepted
    Suspended: Suspended<br/>keys and anchors refused
    Convicted: Convicted for duplicity<br/>retired from the registry
    [*] --> Following: registration
    Following --> Following: advance, every rotation on the way with the outgoing quorum
    Following --> Claimed: suspend, any later rotation signed by the committed next keys, 22 ADA stake locked
    Claimed --> Following: refute by the claimed rotation, jointly confirmed, 13.2 ADA to the treasury and the rest to the refuter
    Claimed --> Following: refute by an earlier rotation strictly between, jointly confirmed, the same split
    Claimed --> Following: advance to the claimed rotation, the same split
    Claimed --> Suspended: settle once the seven-day window has elapsed, freeze bond and stake to the suspender
    Claimed --> Convicted: convict for duplicity, the stake returns to the suspender
    Suspended --> Following: lift, showing the outgoing quorum, the lifter re-posts the freeze bond
```

Reading the diagram: a claim opens the moment a signed rotation from the committed
next keys is shown, because that rotation proves the checkpoint's keys retired,
whether or not the registry can follow it. From then the keys are refused and only
the ending is open: the claimed rotation, or an earlier jointly confirmed one strictly
between the checkpoint and the claim, refutes the claim and the checkpoint follows
whichever refuted it; an unrefuted claim settles after
seven days and the checkpoint is suspended; a duplicity conviction submitted while
the claim is open convicts as it always does and also returns the stake to the
suspender. Settlement is a transaction someone submits once the window has elapsed; the
seven days are the wait before it, not a lock on the checkpoint, and a refutation
is accepted at any time before the settlement transaction. A claim opens only on an
ordinary checkpoint: a suspended checkpoint takes no new claim until it is lifted.

### The suspension claim at release values

| Term | Value |
|---|---|
| wait before a claim can settle | seven days (604,800,000 milliseconds) |
| stake locked by a claim | 22 ADA |
| donated to the registry treasury when a claim is refuted | 13.2 ADA |
| paid to the refuter of a claim | the stake less the donation (8.8 ADA), with the premium when the pool covers it |
| paid to the suspender at settlement | the freeze bond `B` and the stake |
| minimum ADA of a checkpoint output | 5 ADA |
| minimum tip of a request | 1.5 ADA |

The statements of the checkpoint model hold for any positive window and any donation
that is positive and within the stake; these release values are one instance of
them, not what is proved. In plain words they say: a claim opens only on a later
signed rotation that opens the committed next keys; the claimed rotation refutes
the claim, and so does a jointly confirmed rotation strictly between the checkpoint
and the claim, and nothing else does; a refuted stake is split with nothing lost; a
refutation by the claimed rotation or an advance to it can never be followed by a
settlement of that claim; the checkpoint is suspended only by a settlement; once
the window has elapsed the settlement is enabled; the receipts of the settled
rotation lift it; a claim never shields duplicity; and a suspension is not a
conviction. The exact statement for each of these is bound in the review record of
this change.

### Limits of the suspension, in plain words

- A suspension is not a conviction: the checkpoint stays in the registry and
  returns to following the log when the settled rotation's receipts are shown.
- Anyone may present a signed rotation and fund a claim; only a holder of the
  committed next keys can produce that rotation. The chain does not check that the
  claimed rotation is the next establishment event, so a holder who reuses the next
  keys can claim a later rotation straight from an earlier checkpoint; an earlier
  jointly confirmed rotation then refutes it.
- After the window has elapsed, the refutation and the settlement race: whichever
  transaction the chain takes first decides, and a refutation is accepted only
  until the settlement. Someone must submit the settlement; it is an external premise,
  not something the chain does by itself.
- A settled false claim is not undone by the earlier rotation. After settlement
  only the settled rotation, with its outgoing-quorum receipts, lifts the suspension.
- A claim refuted by an earlier rotation can be claimed again with a fresh stake,
  because the claimed rotation then follows the earlier one. Such a claim settles
  when the claimed rotation lacks the outgoing quorum; if it has the quorum, it
  refutes the claim itself.
- A claimant who refutes its own claim recovers 8.8 ADA plus any premium earned and
  loses the 13.2 ADA donation relative to an ordinary advance.
- An earlier refutation moves the checkpoint no further than the same rotation
  could move it as an ordinary advance without any claim.
- The checkpoint follows the rule of this section; the simulator and the freshness
  model it plays still follow the earlier rule. This simulator plays the earlier claim rule: only the first rotation after the checkpoint can be claimed, and a refuted claim pays the whole stake to the refuter. The checkpoint now admits a claim on any later rotation that opens the committed next keys, refutable by an earlier jointly confirmed rotation, and splits a refuted stake: 13.2 ADA to the registry treasury, the rest to the refuter. Tracked in https://github.com/lambdasistemi/cardano-keri/issues/753.

## What the model proves

Stated as theorems in `lean/CardanoKeri/Freshness/Goals.lean`. The bullets on the
claim, its refutation, its stake and its settlement state what the freshness model
proves under its earlier claim rule (the first rotation after the checkpoint,
the whole stake to the refuter); the rule the checkpoint follows is in
[the claim as the checkpoint enforces it](#the-claim-as-the-checkpoint-enforces-it).

- Let `N` be the number of distinct witnesses the checkpoint lists and
  `M = floor((N + F) / 2) + 1` the registry's outgoing quorum (principle XIV).
  A consumer whose minimum exceeds `N - M` plus the witness keys compromised
  accepts a spend only by a key that was the controller's current key within
  its maximum age, unless the rotation retiring that key was made earlier and
  still lacked the outgoing quorum at that age: the suspension's case
  (`fresh_spend_signer_was_current`, `joint_rotation_lag_bounded`). The bound is
  computable from the checkpoint and the registry alone. Four lagging
  witnesses of twelve satisfy a minimum of four and not of five
  (`lagging_witnesses_satisfy_a_low_minimum`); a rotation that replaces the
  roster can leave every listed witness behind, and lacks the quorum
  (`replaced_roster_satisfies_any_minimum`). A consumer that requires none
  accepts a leaked old key (`leaked_key_spends_without_freshness`).
- The attestation is minted only when the replies equal the checkpoint's state,
  its witness list and threshold included (`minted_attestation_witnessed`). One
  attestation serves consumers with different maximum ages
  (`one_attestation_two_maximum_ages`); using it consumes nothing and who holds
  it does not matter; after an advance it no longer matches
  (`attestation_stops_matching_after_advance`).
- Anchored content is accepted only from the genuine log
  (`accepted_anchor_holds_on_a_prefix`). An anchor consumer comparing the
  latest event, with its minimum above the witnesses that had not receipted
  the next event plus the compromised ones, reads the whole log as it stood
  within its maximum age and never accepts a credential revoked longer ago
  (`fresh_anchor_never_misses_an_old_revocation`); comparing only the
  establishment event misses such a revocation
  (`establishment_comparison_misses_a_revocation`). A stale checkpoint starves
  a delegation made under newer keys
  (`stale_checkpoint_starves_a_later_delegation`).
- From the moment a suspension claim is open the checkpoint's keys sign for
  nobody (`no_spend_while_claimed`); the claim ends past the rotation or in a
  suspension at it (`claim_ends_past_the_rotation_or_suspended`).
- A claim on a jointly confirmed rotation fails if anyone refutes it naming
  that rotation before it settles, whether or not the window has elapsed
  (`refuter_saves_a_followable_checkpoint`, `refutation_names_the_claim`); a
  refuter distinct from the claimant takes the claimant's stake (the whole of it in this model; the checkpoint splits it with the treasury), and the
  claimant receives nothing (`refuted_claimant_loses_its_stake`). A willing
  controller can always refute a false claim, whatever its witnesses'
  publicity (`willing_controller_refutes`,
  `controller_refutes_when_the_endpoint_is_down`). Without a refuter the
  healthy checkpoint is suspended
  (`followable_checkpoint_suspended_without_a_refuter`).
- A rotation the registry cannot follow can always be suspended, and a claim
  on it cannot be refuted (`unfollowable_rotation_is_suspendable`,
  `committed_unfollowable_claim_settles`, `unfollowable_claim_stands`); the
  settlement is enabled once the window has elapsed (`settlement_enabled`),
  and that someone submits it is an external premise. Only a claim that
  matured unrefuted suspends (`suspension_only_by_settlement`); the settlement
  pays `B` and returns the stake (`settlement_pays_the_freeze_bond`).
- No claim opens without the rotation signed by the committed next keys
  (`open_claim_names_the_committed_rotation`), and a refuted claim never
  settles (`refuted_claim_never_settles`).
- While suspended, a checkpoint is refused by every consumer, as keys and as
  anchors, and does not advance, whatever attestation exists
  (`no_spend_while_suspended`, `no_anchor_while_suspended`,
  `no_advance_while_suspended`). Only the outgoing-quorum receipts lift it, at
  any time, late receipts included; the checkpoint follows the rotation and
  the lifter re-posts `B` (`suspension_lifted_only_by_quorum_receipts`,
  `late_receipts_lift_a_suspension`, `lifting_follows_the_rotation`).
- With public witnesses a hunter advances the checkpoint and obtains replies;
  with private witnesses no third party obtains a reply, and the drag has no
  bound (`private_witnesses_drag_without_bound`). A willing controller attests
  with private witnesses (`willing_controller_attests_privately`).

## Stories

`lean/CardanoKeri/Freshness/Scenarios.lean` replays them at build time. They play the earlier
claim rule: the claim names the first rotation after the checkpoint and a refuter takes the whole
stake; the checkpoint now splits it, and admits a claim on any later rotation.

| Story | What it shows |
|---|---|
| `leaked-old-key-stale-checkpoint` | an unaware controller rotates; its old key leaks; a consumer requiring no freshness accepts the attacker's spend, a consumer requiring freshness refuses it |
| `honest-reply-names-the-rotation`, `one-compromised-witness` | what the attacker can and cannot mint |
| `hunter-advances-past-the-rotation` | after an advance the old key signs for nobody |
| `four-lagging-witnesses` | twelve witnesses, threshold eight; four never see the rotation and answer with the old state; a consumer requiring four accepts the leaked key, one requiring five refuses |
| `rotation-replaces-the-roster` | the rotation cuts all five listed witnesses; their stale replies satisfy a consumer requiring all five |
| `rotation-replaces-the-roster-claimed`, `rotation-replaces-the-roster-suspended` | the registry cannot follow that rotation; the hunter claims it, nobody can refute, the claim settles; the old key signs for nobody |
| `claim-open-keys-refused` | from the moment the rotation is shown, the old key is refused |
| `late-refutation-before-settlement` | after the window but before anyone settles, the hunter still refutes and takes the stake |
| `forged-roster-refused` | a compromised witness reports another roster; the mint refuses |
| `handover-with-both-quorums` | a complete witness handover receipted by both rosters; the hunter advances |
| `late-receipts-lift-the-suspension` | after a handover suspension, the cut witnesses receipt the rotation late; the suspension is lifted |
| `forged-suspension-never-settles` | an attacker claims a suspension hiding the receipts; a hunter presents them; the claim never settles |
| `endpoint-down-no-hunter-refutes`, `endpoint-down-controller-refutes` | a competitor withholds the receipts and takes down the only public endpoint; no hunter can refute, the controller refutes on chain and takes the bond |
| `healthy-checkpoint-claim-refuted`, `healthy-checkpoint-claim-refuted-by-advance` | a competitor opens a suspension claim on a healthy checkpoint; the hunter refutes (or advances) and takes the competitor's bond |
| `healthy-checkpoint-suspended-without-a-refuter`, `healthy-checkpoint-lifted-after-settlement` | the same claim, unrefuted, suspends the healthy checkpoint and pays `B` to the suspender; later the hunter shows the receipts, lifts it and re-posts `B` |
| `one-attestation-two-maximum-ages` | one mint, two consumers, one too strict |
| `advance-retires-the-attestation` | the attestation stops matching after the advance |
| `establishment-only-misses-the-revocation` | a GLEIF-like authority revokes in an interaction event; the establishment-only comparison misses it, the latest-event comparison does not |
| `delegation-refused-before-the-advance`, `stale-authority-starves-a-delegation` | a stale checkpoint refuses a newer delegation until a hunter advances it |
| `private-witnesses-unbounded-drag`, `public-witnesses-bound-the-drag` | private witnesses: a revoked credential still passes after any delay; public: the hunter reads and attests the revocation |

## Premises and limits

The premises the model takes from outside the chain (an honest witness reports
what it receipted, dated now; witness publicity; what the agent serves; the token name
as a digest) are listed in `lean/EXTERNAL-PREMISES.md`, section "Checkpoint
freshness", with who discharges each.

Every observation of the model (a reply, a receipt, a publicity change, a
transaction) has its own instant, so "before" and "after" are never ambiguous.

Choosing a minimum: a consumer computes `N`, the distinct witnesses the
checkpoint lists, and `M = floor((N + F) / 2) + 1` from the registry's fault
bound `F`, and requires more than `N - M` plus the number of witness keys it
assumes compromised. It is then protected within its maximum age, except
against a rotation that still lacks the outgoing quorum at its cutoff: that
propagation delay is accepted (the ruling on rotation delay), and such a rotation is covered once
someone commits it as evidence, which refuses the key from then on.

When a rotation replaces the witnesses without the outgoing quorum, the cut
witnesses stay honest and stale and no minimum bounds them; the registry
cannot follow that rotation, and a claim with it suspends the checkpoint.

The values of the stake, the window and the donation are terms of the registry's
creation; the release's are in [the table above](#the-suspension-claim-at-release-values).
A settlement returns the claimant's own stake with the freeze bond; it can be
submitted once the window has elapsed, and until it is, a refutation remains
possible and the two race.

## Technical choices and the consumer check library

The model leaves some choices to the technical layer. They are declared here,
before any code relies on them. The table says, for each, what this slice's
code and tests establish and what is left to a later slice.

| Choice | What is fixed |
|---|---|
| The token name | The BLAKE2b-256 digest of the canonical Plutus Data serialisation of one record, laid out below. The layout is protocol surface: both languages produce the same bytes, pinned by generated vectors. |
| Time | Declared: the attestation's date is POSIX milliseconds, the oldest reply's date truncated to the millisecond and never later than the true date, so a consumer's age check is never looser than the model's; a maximum age is a duration in milliseconds; the upper bound is the transaction's finite upper validity bound, and a transaction without one cannot be judged. Established in this slice: the check receives integer milliseconds and compares the upper bound with the date plus the maximum age (tests below, exact at the boundary). Left to the minting policy of the next slice: producing the date, and its truncation. Left to the consuming contract: refusing a transaction without a finite upper bound before the check; nothing here checks that. |
| Minted | The model's "a token with this attestation exists" is: an output among the outputs handed to the check holds a positive quantity of the asset (the attestation policy and the token name). The holder and the datum of that output are not read, and it does not matter whether the output is an input or a reference input. |
| Names the checkpoint state | The attestation is for the consumer's registry and the checkpoint's identifier, its establishment position equals the datum's `sn`, its current keys with their threshold and its next-key digests with their threshold equal the datum's key material. A datum that is not a version 2 live datum, or is malformed anywhere, is the model's absent checkpoint state and is refused as not naming it. |
| Binding by content | Declared: the attestation is bound by its facts, not by an output reference, as the model has it. Established in this slice: the check takes no output reference, and reads from the checkpoint datum only the identifier, the position and the key material (the other fields are checked for shape and not read). No test of this slice spends or tops up a checkpoint output. The witness threshold and the number of witnesses the checkpoint lists are not part of the facts; a consumer that derives its minimum from them reads them from the checkpoint it already reads. |

### The token name

The record is one Plutus Data constructor with ten fields, in this order:

| Field | Data | Meaning |
|---|---|---|
| version | byte string `cardano-keri/freshness-attestation/v1` | domain separation and layout version |
| registry | byte string | the registry's name |
| identifier | byte string | the checkpoint datum's `aid` |
| `s` | integer | the latest event's sequence number |
| `d` | byte string | the latest event's digest |
| `ee` | integer | the establishment event's sequence number |
| `k` | constructor 0 [list of byte strings, threshold] | the checkpoint's current keys and their threshold |
| `n` | constructor 0 [list of byte strings, threshold] | the next-key digests and their threshold |
| `attestedAt` | integer | the oldest reply's date, milliseconds |
| `count` | integer | the distinct witnesses verified |

The threshold is the checkpoint datum's own Data, copied as it stands. The
model fixes one identifier in one registry; the record adds both so that the
name is per identifier. Reference vector (the first row of the name table):
the facts with registry `b8` repeated 32 times, identifier `E` followed by 43
`A`, `s` 4, `ee` 3, one current key and one next key each with threshold
1-of-1, date 1764000000000 and 3 witnesses have the name
`fe5330da9e0319c780d7c2865ee32d8f4c913e322a24a6075b128eb7b17da6a6`.

### The entry points

```mermaid
flowchart LR
  F["facts the consumer is shown"] --> N["token name"]
  N --> M{"an output holds the token?"}
  C["checkpoint datum the consumer authenticated"] --> L{"live checkpoint named by the facts?"}
  M -->|no| X1["refused: not minted"]
  M -->|yes| L
  L -->|no| X2["refused: not the checkpoint state"]
  L -->|yes| T{"latest event, enough witnesses, young enough?"}
  T -->|no| X3["refused: not the latest event, too few witnesses or too old"]
  T -->|yes| OK["accepted"]
```

| | Haskell (`Cardano.KERI.AID.Freshness`) | Aiken (`cardano_keri/freshness`) |
|---|---|---|
| The check | `fresh` | `fresh` |
| The wallet's check | `walletFresh`, `walletRequirement` | `wallet_fresh`, `wallet_requirement` |
| The token name | `attestationName`, `serialiseAttestation` | `attestation_name`, `serialise_attestation` |
| The verdict | `Either Refusal ()` | `Verdict` (`Accepted` or `Refused`) |

`fresh` takes the consumer's attestation policy and registry, its optional
requirement (minimum witnesses, maximum age), the comparison (establishment
event, or the latest event with the log's digest at a position), the upper
bound, the facts it was shown, the checkpoint datum and the outputs to search.
A consumer that requires nothing accepts. Otherwise the clauses are checked in
the model's order and the first to fail is the refusal: no attestation, not
minted, not the checkpoint state, not the latest event, too few witnesses,
too old. The wallet's check is `fresh` with no minimum, a window given in
minutes and the establishment comparison.

The check is a pure read. It consumes nothing and does not look at who holds
the token.

What the library does not do:

- It does not authenticate the checkpoint output. The consumer passes the
  datum of an output it has already authenticated with
  [the consumer predicate](consumer-identity.md).
- It does not see the transaction. The consumer passes the outputs among its
  inputs and reference inputs, and refuses a transaction without a finite upper
  bound before calling it.
- It does not mint, burn or deploy anything. The [minting policy](#the-minting-policy)
  is code of the repository; [the commands](#the-commands-and-the-deployment) publish it and mint its tokens.

### How it is checked

| Theorem or invariant | Where it is exercised, in both languages |
|---|---|
| The check follows the model | every spend and consume cell of the Lean trace corpus whose result is accepted or one of the six refusals, projected to the library's inputs, with the Lean's recorded verdict as the expectation (`scripts/freshness-vectors.mjs`) |
| `fresh_ok_iff`, `fresh_refusals` | the 256 combinations of the eight clauses: accepted exactly when the equivalence says, otherwise the first failing clause in the model's order |
| `one_attestation_two_maximum_ages` | one held attestation, two consumers with different maximum ages: one accepts, one refuses as too old |
| `attestation_stops_matching_after_advance` | the same held attestation after the checkpoint advances is refused as not naming the checkpoint state |
| `mismatched_attestation_refused_by_spend`, `mismatched_attestation_refused_by_consume` | positions other than the checkpoint's, with and without the token, establishment and latest-event comparisons |
| `fresh_acceptance_needs_a_token` | no output, other tokens, a zero quantity and another policy are refused as not minted |
| `spend_keeps_tokens`, `spend_ignores_holder` | any holder, with or without a datum, once or twice, in any position: same verdict, outputs untouched |
| The token name | 33 facts with serialisation and name from an independent encoder: each field changed alone, swapped keys, several keys, a weighted threshold, a digest over 64 bytes, a time beyond 32 bits, and the 15 attestations that a spend or consume cell of the oracle presents or that sit in a state some oracle cell starts from; the 5 attestations that only a mint cell produces are not carried (minting belongs to the next slice) |

The oracle's spend and consume cells that end accepted or in one of the six
refusals of the check are 103 (55 accepted; 25, 3, 7, 4, 4 and 5 refused, one
count for each refusal in the model's order), and they fold into 55 distinct
inputs. The other cells of the oracle are not projected: spend and consume
cells refused for another reason belong to the checkpoint machine, and the
mint and burn cells are projected in [the minting policy](#the-minting-policy). The oracle holds
one registry and one identifier, so the per-identifier naming is exercised by
the stories and the name table, not by the oracle. During development the
check and the record were also mutated by hand, one clause, one fact or one
field at a time, and each mutant failed a test; that campaign is not part of
the repository's checks. What these tests do not establish: that a consumer passes the library the datum of an
authenticated output, or the outputs of its own transaction.

## The minting policy

The model's `Action.mint` and `Action.burn` are implemented as a minting policy
in Aiken (`onchain/validators/freshness_attestation.ak`, library
`cardano_keri/freshness_mint`), its counterpart in Haskell
(`Cardano.KERI.AID.Freshness.Mint`) and the codec of keripy's key-state replies
(`Cardano.KERI.AID.Freshness.Reply`). They are code and tests of the
repository's checks. The commands that publish it and mint its tokens are
[described below](#the-commands-and-the-deployment); nothing has been run on a public network.

The policy is applied to two release constants only, the Singular state policy
and the application policy, never to a registry. A policy hash therefore serves
every registry created by the release, with no new registration and no change
to a registry script; the registry and the identifier are bound by the token
name.

### What a mint checks

```mermaid
flowchart LR
  R["redeemer: seed, identifier, shared facts, replies"] --> A{"a reference input holds one unit of the identifier's representative asset, with a Live datum for it?"}
  A -->|no| X1["refused: not the checkpoint state"]
  A -->|yes| H{"each reply rebuilt from the shared facts and its parts verifies under the key at its position?"}
  H -->|no| X2["refused: reply not held"]
  H -->|yes| P{"positions strictly increasing and inside the list?"}
  P -->|no| X3["refused: duplicate or unlisted witness"]
  P -->|yes| S{"shared facts equal the checkpoint's key material and witnesses?"}
  S -->|no| X1
  S -->|yes| D{"every reply date no later than the last valid instant?"}
  D -->|no| X4["refused: future dated"]
  D -->|yes| M["mint one unit of the token named by the facts"]
```

### Technical choices declared before the code relies on them

| Choice | What is fixed |
|---|---|
| The checkpoint | The redeemer names the registry's seed and the identifier. The policy requires a reference input holding exactly one unit of the identifier's representative asset (state policy; name from the registry name and the identifier's text, as in [the consumer identity](consumer-identity.md)) and reads its inline datum as a version 2 Live datum of that identifier. A pending, undecodable or absent datum is the model's `checkpointState = none`. The address is not checked; the premise below discharges it. |
| Reply form | A reply is a keripy `rpy` on route `/ksn/<witness>` with its non-transferable signature. The facts the replies agree on (`s`, `p`, `d`, `et`, `kt`, `k`, `nt`, `n`, `bt`, `b`, `c`, `ee`, `di`) are carried once; per reply only the position of the witness, the route text, the reply's own digest and date, `a.f`, `a.dt` and the signature. The policy rebuilds each reply's exact bytes and verifies the Ed25519 signature with the key at that position of the checkpoint's list. Agreement of the facts therefore holds by construction: a reply signed over other facts is not held. The model's reply date is the reply's own top-level `dt`, not `a.dt`. |
| Clauses that are structural on chain | `replyNotHeld` is a signature that does not verify, or a route that is not the text of the listed witness; `duplicateWitness` is a position that does not strictly increase, `unlistedWitness` one outside the list; `expiredValidity` is the ledger's validity check plus the policy's refusal of a transaction without a finite upper bound; the controller's unwillingness is off chain. A reply or a date not in keripy's fixed form is refused as malformed, which has no Lean name. |
| State comparison | The shared facts equal the datum: `ee.s` is its `sn`; `kt`, `k`, `nt`, `n` its key material, `b` the raw witness keys spelled as `B` texts, `bt` its `toad`. `ee.d` is not compared: the datum holds no establishment digest. Every threshold is spelled as keripy writes it in a reply, the repository's own spelling (`respell_threshold`): a quoted lowercase hexadecimal count (`"0"` for the empty next keys of an abandoned checkpoint), the array of fraction strings of a weighted threshold, an array of arrays for several clauses, a denominator of one left out. Group weights are not read by the consumer decoder of the checkpoint (Lean `threshold?`), so a datum holding one is not a Live checkpoint to any consumer and the mint refuses it as not naming the checkpoint. |
| Dates | keripy writes `dt` as fixed-width UTC text, so the policy compares each reply date with the last valid instant rendered once as text, and parses only the oldest date to milliseconds, truncated: `.999999` floors, never rounds up. |
| Last valid instant | For the mint the model's `upper` is the transaction's last valid instant: an inclusive finite bound is that value, an exclusive one is a millisecond earlier. `futureDated` is a reply dated after it. (The consumer check keeps the bound value, as its time choice states.) |
| The token | One unit of one name, the name of the facts the policy verified. The name's `d` is the 44-character qualified text of the latest event's digest, as the identifier is. A burn is any transaction whose quantities under the policy are all negative; nothing else is checked, the ledger enforces that the burner holds the tokens. |

### How the Lean refusals map to the chain

On chain a refusal is a failed script; the names are labels of the tests. The
chain accepts exactly the cells of the model that the model accepts and
refuses exactly the cells it refuses. Only the attribution of a refusal
differs, in the classes below; each such row of the vectors carries both names
and the reason, and the generator fails on any other difference.

| Lean | On chain | Reason |
|---|---|---|
| `disagreeingReplies` | `replyNotHeld` | the facts are carried once, so a reply signed over other facts does not verify; the Haskell builder's codec refuses these replies with the Lean's name |
| `expiredValidity` | the same name, for a transaction with no finite upper bound | an upper bound earlier than now never reaches a script: the ledger refuses the transaction |
| `replyNotHeld` of a witness the checkpoint does not list | `unlistedWitness` | with no key at that position there is nothing to verify, so the position clause is reached first |
| burn `noToken` | accepted by the script | the ledger refuses a burn of a token no input holds; the policy checks no input |

### The premise: an output holding the asset with a Live datum is the checkpoint

The policy reads one thing: an output holding exactly one unit of the
identifier's representative asset with an inline datum that decodes as a
version 2 Live datum for that identifier is the registry's current checkpoint.
It does not rely on the asset being held by the checkpoint output for its whole
life. The code for each placement of the asset:

| Placement | Where the asset is | Code |
|---|---|---|
| Mint | one unit, in the holding the booking committed to and in no other output; at the checkpoint credential the registry's configuration names, with a Live datum | `singular_state.mint` (the tokens of registered keys are minted only by a fold that spends the state); `fold.registration_placement`, `fold.registration_mint` |
| Retention | in the successor at the checkpoint script's own address, with the datum the spend writes; a payee output holds none; a conviction leaves one output holding it, at the script's own address with the pending-termination datum | every spend of `checkpoint_register` (`quantity_of(own_input.output.value, registry.policy, aid_name) == 1`, `quantity_of(mint, registry.policy, aid_name) == 0`, the successor's value); the retired spend refuses everything |
| Release to the application | in a termination request at the application's address with **no datum**, beside the termination approval, until the fold | `checkpoint_register` release; `application/termination.termination_shape` (`output.datum == NoDatum`) |
| Burn | gone | `fold.termination_held`, `fold.termination_burn` |

Between a termination booking and its fold the application holds the unit with
no datum, and before that the pending output holds it with a datum that is not
a Live one; the datum clause refuses both (the vectors hold the asset with no
datum, with only the hash of a datum, with a pending datum and with an
inline datum of another shape). So the policy accepts a checkpoint only in a
state where the scripts put a Live datum beside the asset. The premise rests on
these scripts as released and on the ledger's accounting of values; no
registry script is changed, and the compiled hashes of the registry scripts do
not move (the identities table of
[the registry identities](../architecture/registry-identities.md) is
unchanged).

### Measured cost of one mint

Measured at commit `8a1d8777`, in one run of `aiken check -m
'freshness_attestation_tests.{..}'` from `onchain/` (the pinned compiler,
Aiken v1.1.23). The later commits of this branch change this page and nothing
the run reads. Twelve listed witnesses and twelve replies, the comparison of
the witness list included (`budget_twelve_witnesses_twelve_replies`, the real
handler on a full test transaction, the fixture's plumbing included):

| | measured | limit | share |
|---|---|---|---|
| memory | 10,319,081 | 14,000,000 | 73.7% |
| CPU | 3,998,872,501 | 10,000,000,000 | 40.0% |
| redeemer | 3,701 bytes | | |

The six real replies (`mints_one_unit_of_the_name_of_the_facts`) cost
6,030,388 memory and 2,280,416,909 CPU with a 2,027-byte redeemer. The two
redeemer sizes are asserted by tests of the same module
(`the_redeemer_of_twelve_witnesses_and_twelve_replies_is_3701_bytes`,
`the_redeemer_of_the_six_real_replies_is_2027_bytes`), so a drift fails
instead of going stale. The unapplied script is 9,810 bytes (`aiken build`, the
`freshness_attestation.freshness_attestation.mint` validator), to be carried
as a reference script. The execution units fit the transaction limits; whether
the whole transaction fits 16,384 bytes is not measured here: the transaction
bytes need the transaction builder, and are measured against the limit on a
devnet, [below](#measured-size-of-the-mint-transaction). The cost model is the pinned compiler's, not
compared with the parameters on chain today.

### How it is checked

| Invariant | Where it is exercised, in both languages |
|---|---|
| mint follows the model | every distinct projected mint cell of the Lean trace corpus the chain decides (268 of the 317 rows, counted at the same commit in `onchain/lib/cardano_keri/freshness_mint_vectors.ak`: 268 `row_mint_` functions, 317 rows in all) through the policy, and through the transaction with one unit of the claimed token; each refusal of the chain has rows (`scripts/freshness-mint-vectors.mjs`) |
| the minted name is the facts | the name of each accepted row from an independent encoder; a tampered name, two units and a second name are refused |
| real replies | the six real replies of a public preprod test identifier at sequence number 1 mint against a datum of their state; the replies of sequence number 0 are refused against the later datum; one flipped signature byte is refused; file order is refused |
| the checkpoint is authenticated | no reference input holds the asset; another identifier's asset; two units; the unit with no inline datum, with only a datum hash, with a pending-termination datum, with an inline datum of another shape, with the datum of another identifier; the unit at the application's address with no datum beside the termination approval (with and without a datum hash) |
| roster bound | a roster, a threshold or a key set other than the checkpoint's is refused |
| dates | the oldest date floors; a reply at, one millisecond before and one after an inclusive and an exclusive bound; a microsecond after is refused |
| thresholds | the empty next keys with `nt` 0, weighted current and next thresholds of one and of several clauses; a threshold spelled in the other form is refused |
| burn | any holder, several names at once, no redeemer, no reference input; a positive quantity beside is refused; every burn cell of the oracle |
| codec | the real replies parse, split and rebuild byte for byte; every truncation and every one-byte deletion of a real reply is an error, never an exception |

What these checks do not establish: the policy ran under the ledger's own evaluation and on a local chain
([below](#how-it-is-checked-on-a-ledger)), not on preprod; the cost model was not compared with the chain's parameters; only the replies of
one keripy version are exercised.

## The transaction builders and the devnet journey

The mint and the burn of the attestation are built by Haskell builders
(`Cardano.KERI.Deployment.Registry.Transaction.Attestation`, in the registry's
transaction builders) on Singular's transaction-building code and its ledger
provider interface: the same payer, funding and balancing as the registry's own
transactions, the checkpoint read through the provider's output query, no
Koios-specific code. The builders are tested on a local chain; the commands that call them are
[described below](#the-commands-and-the-deployment).

### Technical choices declared before the code relies on them

| Choice | What is fixed |
|---|---|
| Builders | `mintRequest` reads the replies as a keripy CESR stream with the codec of the policy and finds each witness's position in the checkpoint's list; `findCheckpoint` takes the output the provider says holds the identifier's representative asset (the query is `HoldingAsset`), and refuses none, several, a quantity other than one and a holder whose datum is not a live version 2 checkpoint; `mintAttestation` judges the replies at the transaction's last valid instant with the Haskell counterpart of the policy, then builds one mint with a finite upper validity bound, the checkpoint and the policy as reference inputs. The policy is read from the output that publishes it as a reference script (without one it is carried in the witnesses). `claimAttestation` builds the mint of a stated name without judging it, so that a test can show the chain refusing it; `burnAttestation` spends the outputs given and burns the units they hold. |
| Where a consumer finds the facts | The minted token is paid to the payer in an output whose inline datum is the record the token name hashes: `Constr 0 [domain, registry, aid, s, d, ee, k, n, attestedAt, count]`, the facts of [the token name](#the-token-name). The datum carries no authority: a consumer hashes it and looks for the token of that name under the policy, so a wrong datum only fails to match. This is a convention of the builder and not a rule of the policy: the policy checks the token's name and nothing about where it is paid or with what datum. A token moved without its datum needs its facts from elsewhere; the mint redeemer, which is on chain, carries them. |
| The example consumer | `consumer_attestation_example_test_release` in the test release (a project of its own, `onchain-test-release`, outside the shipped blueprint), parameterised like the wallet of the design: the window in minutes, no minimum count, the establishment comparison. It authenticates the checkpoint with the consumer predicate of the registry and applies the check of the consumer library with the attestation read as a reference input. The facts are the datum exactly as the output holds it: the whole record, its domain tag included, must hash to the name of a token of the policy that the same output holds, so a datum that differs in any field, the tag too, is no attestation. A transaction without a finite upper bound is refused before the check. |
| Transaction size | The full mint transaction is measured in bytes on the devnet against the limit of 16,384, with twelve witnesses and twelve replies: the checkpoint of a witnessed inception of twelve witnesses registers on the devnet through the production booking and fold. |

### Measured size of the mint transaction

One run of the shard `e2e-attestation` (`nix build .#checks.x86_64-linux.e2e-attestation`)
at commit `6f9f2b40`, the devnet of the checkpoint journeys, the policy published
as a reference script, the transaction as submitted and signed by one key:

| replies | witnesses listed | transaction bytes | limit |
|---|---|---|---|
| 12 | 12 | 4,549 | 16,384 |
| 3 | 3 | 2,210 | 16,384 |

The twelve-reply transaction fits one transaction with room to spare, so the
mint is not split. The figure is of the transaction with the policy read by
reference; a transaction that carried the policy in its witnesses is not measured.

### How it is checked on a ledger

| Invariant | Where it is exercised |
|---|---|
| mint on a genuine checkpoint | the registration of the advance story's identifier through the production booking and fold, three witnesses whose seeds the journey holds; the mint of their replies settles, the token is under the policy with the name of the facts, and the output's datum hashes to that name |
| mint refusals on chain | replies dated after the transaction's last valid instant are refused by the policy; after the checkpoint advances (which cuts one witness and shifts the others) the replies of the state before it, from the witnesses the successor still lists at their positions in its list, are refused by the policy for the state clause alone: the same signed replies had minted before the advance, and the counterpart of the policy, which checks the clauses in the Lean's order, names the state clause for those inputs |
| consume reads without spending | the example consumer settles two spends with the same attestation, and refuses by its script a spend with no attestation, with the attestation of the state before the advance and with an attestation older than its window; each refusal is checked against the consumer library's verdict over what the chain holds (`noAttestation`, `notCheckpointState`, `tooOld`), with the consumer predicate's own clauses all holding; one attestation is judged by two consumers whose windows lie on the two sides of its age (on the devnet the one twenty-minute-old attestation is refused by the window of five minutes and accepted by the window of thirty; in the hand-built transactions one seven-minute-old attestation is refused at five and six minutes and accepted at seven and ten), and a datum that differs from the genuine record in its domain tag alone is refused |
| burn | the holder's burn settles; a burn of a unit the inputs do not hold is refused by the ledger's balance, not by the policy |
| the builders, row by row | of the 317 mint rows of the oracle, 68 accepted rows are read from a CESR stream, built and accepted by the compiled policy under the ledger's evaluation, each minting the token the generator names; 47 refused rows are refused by the builder with the oracle's clause and by the policy when the same name is claimed; 71 rows stop at the codec, which names the Lean's clause (a witness twice, a witness the checkpoint does not list, replies that disagree), and no transaction exists for them; the other 131 (the rows that keep no signed replies, such as the empty and the expired ones, and the rows with no single checkpoint or no finite upper bound) do not reach the builders and are judged by the row tests of the policy itself (above). The counts are asserted by the first example of `RegistryAttestationSpec`. The lookup of the checkpoint is exercised for none, one, several, another asset, two units, a datum that is not live and a failed read; the twelve-reply mint is under the size limit |

Each row of this table is established by the check it names, at commit `6f9f2b40`: the three examples of the shard `e2e-attestation` (`AttestationE2ESpec`), the examples of `RegistryAttestationSpec` in the suite `deployment-tests`, and the twenty tests of the test release run by name by the check `test-release-aiken`. The commit that carries this page changes the page alone.

What these checks do not establish: the witnesses of the journey are test keys, so
the replies are in keripy's layout (the codec of the policy rebuilds each byte from
parts that the real keripy replies of the earlier slice reproduce) but are not keripy's
own output; the lookup of the checkpoint is served by the devnet's node and not by a
Koios provider; nothing runs on preprod.

## The commands and the deployment

Four commands of `ckeri` put the policy on a chain and use it: `ckeri attestation publish`, `mint`, `read` and `burn`. They are read by Singular's reader as the registry
commands are, and every one that spends leaves through Singular's write path: signed in the run, or staged in a bundle for an external signer who signs it with
`ckeri wallet sign` and sends it with `ckeri wallet submit`. The user's page is [Attest the freshness of a checkpoint](../user/attestation-journey.md).

### Technical choices declared before the code relies on them

| Choice | What is fixed |
|---|---|
| Deployment | The policy's id is a constant of the release: it is applied to the state script and to the application, which every registry of a release shares. It is published once per network, as the reference script of an output of the publisher's wallet, by `ckeri attestation publish`, which names the registry only to find the two constants. `ckeri registry deploy` is not changed: it does not publish the policy, so a registry deployed by an earlier release, and the receipts and scripts of every registry, stay as they were. |
| The record of the publication | `--attestation-reference-out FILE`: a JSON document of five fields (`schema_version` 1, `network` 0 or 1, `policy` the 28-byte hash in hexadecimal, `reference` the transaction id and index of the output that carries the script, `program_bytes` the size of the applied program). It is written once and never replaced. It is written when the transaction is built, whose identity is the same signed in the run or staged, so the external route leaves it too; a publication that never reaches the chain leaves a record of an output that is not there, which `mint` and `burn` refuse by name before they build (the output is gone, or holds another script, or the record names another policy than the registry's constants give, or another network). |
| Mint | `ckeri attestation mint --aid ID --replies FILE --attestation-reference FILE`. The file is keripy's own CESR stream of the witnesses' replies; nothing is fetched. The checkpoint is read at the registry's checkpoint address, the replies are judged with the policy's rules at the last valid instant of the transaction, and a refusal names the Lean's clause before anything is built. |
| Read | `ckeri attestation read --aid ID`: provider and registry, no signer, nothing spent. It lists the tokens of the policy whose datum is the facts record that hashes to the token's name, for this registry and this identifier, and for each its facts, its age against the provider's latest block time, its replies, and whether it names the checkpoint's current state. The last is the consumer library's `fresh` asked with no minimum count and no maximum age, so the verdict is the library's own and not a second reading of the clause. |
| Burn | `ckeri attestation burn --token-name HEX --attestation-reference FILE`: one output of the wallet that holds the unit is spent and one unit is burnt, as the model's burn removes one token. An output that still holds a unit of the policy is paid back to its address with its datum and its other assets; one that holds none is not, and what else it held returns to the wallet in a plain output. A unit the wallet does not hold is refused by name; the ledger's balance is what forbids the rest. |
| Identities | The policy's hash and the size of its program are rows of [the identities page](../architecture/registry-identities.md), derived by the identities derivation, which stops unless the policy is the same for two reference seeds. |

### How it is checked

| Invariant | Where it is exercised |
|---|---|
| the commands on a devnet | the shard `e2e-registry-attestation`: through the installed `ckeri`, a registry is deployed, a witnessed identifier registered and folded, the policy published, the replies of its twelve witnesses minted, the attestation read as naming the checkpoint's state, the checkpoint advanced, the attestation read as no longer naming it, a mint of the replies of the state before the advance and a burn of a unit nobody holds refused with nothing spent, the attestation burnt and read as gone; every spend of the attestation commands is staged, inspected, signed offline and sent by Singular (the registry's own deployment in the same journey is signed with a key file) |
| refusal names | `RegistryAttestationCommandSpec`: the empty file, a witness twice, a witness the checkpoint does not list and replies that disagree are refused with `noReplies`, `duplicateWitness`, `unlistedWitness` and `disagreeingReplies`, a state other than the checkpoint's with `notCheckpointState`, and none of them with the name of a constructor of the implementation |
| one burn, one unit | `RegistryAttestationCommandsSpec`: two units in two outputs leave one after one burn, two units in one output leave one that keeps its datum, and `read` finds the one left; the last unit burnt from an output that also holds an unrelated token returns that token in an output with no datum; the burn of a unit not held is refused by name, and the journey asserts that no bundle is staged by the refusal |
| minting has no age limit | `RegistryAttestationCommandsSpec`: replies dated before the last valid instant mint whatever their age, replies dated after it are refused as `futureDated`; how old an attestation may be is each consumer's check (`fresh`) |
| a publication reports what it saw | `RegistryAttestationCommandSpec`: on the staged route and on the signed route, with the record path taken before it is written, and the render of the one refusal made after a transaction exists |
| read is the model's check | `read` prints the library's verdict; its examples change the checkpoint's sequence and require the attestation of the state before to be reported as not naming it, and require a token whose datum does not hash to its name, or whose facts are another identifier's, to be absent |
| the policy id on the identities page | the page publishes the id of the registries `ckeri registry deploy` creates (protected): `RegistryCommandSpec` derives it from the terms the command builds under several settings, and the journey requires the id it publishes to be the one the page's derivation gives (`deployedFreshnessPolicy`); `scripts/check-identities.sh` requires the page to be that derivation |
| the policy is the release's | the journey derives the policy from the blueprint and the registry's two constants and requires the record, the script the chain holds at the recorded output and the minted policy to be it, and the mint and the burn to read it as a reference input and carry no script |
| signing route | no flag takes a secret; every spend takes exactly one signer; the refusals come before any file is read (the command-surface and signer-flag checks) |
| registry untouched | the identities derivation, which gives the same values for the twenty-five rows of the registry as before |

What these checks do not establish: nothing runs on a public network; the witnesses of the journey are test keys, so the replies are in keripy's layout and not
keripy's own output; the replies file is made by the journey and not fetched from a KERIA agent, whose endpoint this page documents but the repository does not run;
a token moved without its datum is not found by `read`.

### Not in this issue

Fetching the replies through the signify client library, and through a mailbox server, is not built: the commands take the file, which a KERIA agent of the
`signed-key-state` branch of `lambdasistemi/keria` gives with `POST` and `GET /states/signed`, as the user's page says.

## Composition with the checkpoint machine

The checkpoint machine carries the suspension: a checkpoint's live datum has an
ordinary form, a claimed form and a suspended form. The checkpoint validator, the
change policy and the transaction builders implement the rule of
[the claim as the checkpoint enforces it](#the-claim-as-the-checkpoint-enforces-it),
and the devnet journeys exercise it: a refutation by the claimed rotation, an earlier
refutation, a settlement, a lift, and a conviction during a claim. The checkpoint model's
statements for it are bound to those checks in the review record of this change.

The position here corresponds to the checkpoint's sequence number. While a claim is
open, an advance is accepted only to the claimed rotation, with its digest; an earlier
jointly confirmed rotation refutes through its own move; a target past the claim is refused.
Someone must still present the receipts before settlement to win the refuter's share of the stake.

A claim adds the claimant's stake to the checkpoint and is made on a checkpoint that has
not paid its freeze bond. The relay pool can be empty. While the claim is open, a consumer
refuses the keys and keeps the usual age, freeze and poison checks for anchors. Settlement
pays the claimant the freeze bond and the stake, leaves the deposit `D` in place and blocks both
uses. Anyone who brings the settled rotation's receipts and posts a new freeze bond can lift
the suspension. The ordinary rotation premium still depends on the pool.

A separate conviction for duplicity can retire a checkpoint after settlement; its refund
excludes the bond already paid. A conviction during an open claim convicts as it would
without the claim and returns the stake to the suspender.
