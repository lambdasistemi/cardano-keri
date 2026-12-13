# Freshness of a checkpoint

!!! info "Plan"
    This page describes work that cardano-keri 0.7.0 does not do. It is a plan,
    not a description of the released system: see [What 0.7.0 does](../what-it-does.md).
    The design is accepted, stated and proved in Lean; the only part that
    ships is the [consumer check library](#technical-choices-and-the-consumer-check-library),
    in Haskell and in Aiken. No validator, minting policy or `ckeri` command uses
    it yet. The stories are playable in
    [the freshness simulation](../simulator/freshness/index.html).
    The model is the library `CardanoKeriFreshness` under
    `lean/CardanoKeri/Freshness/`; its ledger is `lean/FRESHNESS-MUTANTS.md`.
    Evidence and measurements: [#725](https://github.com/lambdasistemi/cardano-keri/issues/725).

A checkpoint on Cardano carries no evidence that it is current. After a
controller rotates away from a key, that key keeps signing under a checkpoint
nobody advanced. This page records how the system protects the party that
consumes a checkpoint, and what it proves.

## The rulings (2026-12-12)

The operator's words are quoted as spoken; the precision that follows each
was added in the same conversation.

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
whose rotation is ineligible goes from stale to dead in that registry.

**R12. The superseded conviction is a bonded claim that can be refuted.**
> "The goal is discovering a valid conviction, so that a [KEL] that cannot proceed on Cardano is always convictable." … "providing less witnesses. So, proving that the rotation is not joint. That's always possible, which means that this is adversarial, and so if it's proven false, the hunter has to be slashed alive."

> "So the hunter will bet that this is a valid conviction, and the other hunters will try to get that bet by proving him wrong."

The ground is any rotation following the checkpoint's establishment event,
signed by the committed next keys, so every KEL that cannot proceed is
convictable. Presenting it claims the rotation is not jointly confirmed; the
chain cannot check that claim, because the convictor chooses which receipts to
show. So the claim is bonded and refutable: the convictor commits the evidence
with a bond; during the maturation window anyone refutes it by showing the
outgoing-quorum receipts over that same rotation (equivalently, by advancing
the checkpoint past it). A refuted conviction fails and the convictor's bond is
slashed and paid to the refuter. An unrefuted one settles and the checkpoint is
dead. Not ruled yet: the size of the bond, the window length, and the
settlement of the checkpoint's own deposit.

**R13. Consumers refuse the checkpoint's keys from the moment the rotation is shown.**
> "Should consumers refuse the checkpoint's keys from the moment the rotation is shown, instead of waiting for the bet to settle?" — "Yes, I think that's correct."

The rotation signed by the committed next keys proves the checkpoint's keys are
retired, joint or not; only the claim "not joint" is a bet. From the commitment
of that evidence on chain, the checkpoint is refused as keys. The bet decides
only the ending: an advance past the rotation (joint, refuted, convictor
slashed) or death (unrefuted).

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
this is the refutation of the bonded claim (the convictor's bond goes to the refuter). After
settlement the conviction has already paid out and stays paid; reviving the
checkpoint requires posting its deposit again. This keeps principle XIV's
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
validator. The suspender's stake is held in the checkpoint output for the length
of the window, next to the deposit and the freeze bond; refutation pays it to
the refuter, settlement returns it to the suspender with `B`. This slice states
the freshness model and its correspondence; the checkpoint machine follows,
then the validators and builders.

**R19. Rotation delay is accepted; a forged suspension must never settle.**
> "Delays in the effect of a rotation are expected anyway. What really counts is that attacker forged suspension doesn't end up in conviction if it is unprovable."

The keys guarantee is the one stated: the signing key was current within the
consumer's maximum age, or the rotation retiring it still lacked the outgoing
quorum at the consumer's cutoff. The residual is the propagation delay of a
rotation, inside the consumer's maximum age: a rotation still short of its
quorum is covered only once someone commits it as evidence. The guarantee that
counts is the soundness of the suspension: no claim opens without a rotation
signed by the keys the checkpoint commits as next; a claim against a jointly
confirmed rotation is refutable, and a refutation submitted before settlement
always defeats it; the suspension settles only when no refutation came before
settlement; late receipts lift it even after settlement.

## The machine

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
| `advance` | any party | a later establishment event the party can obtain, every establishment event on the way carrying the outgoing quorum of the roster before it (principle XIV) | the checkpoint moves; an open claim is refuted and its bond paid to the advancing party |
| `suspend` | any party | no claim open; the first establishment event after the checkpoint, whose key is the checkpoint's committed next key, obtainable by the party | a claim, with the registry's bond, opened now; the stake is held in the checkpoint |
| `refute` | any party | an open claim naming the presented rotation, until it settles; that rotation carries the outgoing quorum; obtainable | the checkpoint advances to the rotation; the claim is gone; its bond is paid to the refuter |
| `settle` | any party | an open claim whose window has elapsed | the checkpoint is suspended; the freeze bond `B` and the stake are paid to the suspender |
| `lift` | any party | suspended; the settled rotation carries the outgoing quorum; obtainable | the checkpoint follows the rotation and is no longer suspended; the party re-posts `B` |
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
    [*] --> Following: registration
    Following --> Following: advance, every rotation on the way with the outgoing quorum
    Following --> Claimed: suspend, with the rotation signed by the committed next keys, the stake is locked
    Claimed --> Following: refute or advance, showing the outgoing quorum, the stake goes to that party
    Claimed --> Suspended: settle, once the window has elapsed with no refutation, freeze bond and stake to the suspender
    Suspended --> Following: lift, showing the outgoing quorum, the lifter re-posts the freeze bond
```

A consumer's freshness check, when it requires any: the presented attestation
is a minted token, names the checkpoint's establishment event (and, for an
anchor consumer comparing the latest event, the presented last event), counts
at least the consumer's minimum, and is no older than the consumer's maximum
at the transaction's upper validity bound.

## What the model proves

Stated as theorems in `lean/CardanoKeri/Freshness/Goals.lean`:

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
  refuter distinct from the claimant takes the claimant's stake, and the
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

`lean/CardanoKeri/Freshness/Scenarios.lean` replays them at build time:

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

Open: the values of the bond and the window (security parameters of the
registry's creation). A settlement returns the claimant's own stake with
the freeze bond; it can be submitted once the window has elapsed, and until it
is, a refutation remains possible and the two race.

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
- It does not mint, burn or deploy anything. No policy issues attestation
  tokens yet, so no real token can be presented to it; the next slices add the
  policy and the commands.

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
mint and burn cells belong to the minting policy of the next slice. The oracle holds
one registry and one identifier, so the per-identifier naming is exercised by
the stories and the name table, not by the oracle. During development the
check and the record were also mutated by hand, one clause, one fact or one
field at a time, and each mutant failed a test; that campaign is not part of
the repository's checks. What these tests do not establish: that a consumer passes the library the datum of an
authenticated output, or the outputs of its own transaction.

## Composition with the checkpoint machine

[The proposed checkpoint extension](https://github.com/lambdasistemi/cardano-keri/issues/734)
lives in `lean/CardanoKeri/CheckpointSuspension.lean`. Its statements and
examples build separately with `lake build CardanoKeriCheckpointSuspension`.
The current validator and builders still use the original checkpoint.
A later change will fold the extension into `Checkpoint.lean` together
with the validator, builders and their conformance checks.

The position here corresponds to `Live.sn`. Each checkpoint rotation installs
one establishment event. If an advance covers several rotations, the first
must refute the claim with receipts for the exact event, including its digest.
The model records when those receipts become available. Someone must still
present them before settlement to win the stake.

A claim reserves the freeze bond `B` and adds the claimant's stake to the
checkpoint. A checkpoint that already paid `B` for an ordinary freeze cannot
reserve it again. The relay pool can be empty. While the claim is open,
`consumableKeys` refuses the keys and `consumableAnchors` keeps the usual
age, freeze and poison checks. Settlement pays the claimant both bonds,
leaves the deposit `D` in place and blocks both uses. Anyone who brings the
receipts and posts a new `B` can lift the suspension. The ordinary rotation
premium still depends on the pool.

A separate conviction for duplicity can retire a checkpoint after settlement.
Its refund excludes the bond already paid. Conviction during an open claim
remains outside these statements pending a decision on the stake.
