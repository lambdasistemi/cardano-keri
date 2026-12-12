import CardanoKeri.Freshness.Machine
import CardanoKeri.Freshness.Scenarios
import CardanoKeri.Freshness.Lemmas

/-!
# Freshness guarantees

STATEMENTS mode: every proof is `sorry` until the statement audit returns.
Each theorem's comment gives its Given/When/Then, the ruling it answers and
the story that exhibits it (`Scenarios.lean`). `lean/FRESHNESS-MUTANTS.md`
names the mutant of the machine expected to falsify each one.

Groups:

1. the evidence: what a held reply and a minted attestation carry;
2. consuming as keys (R1, R2, R5.1), with witnesses that lag (R10);
3. one attestation, many consumers (R3, R9);
4. consuming as anchors (R5.2, R6, R7, R10);
5. willing and unwilling controllers, public and private witnesses (R4, R7);
5b. the suspension, a refutable bonded claim, its lifting, and joint
    confirmation (R11 to R15, principle XIV);
6. inversions: the exact guards and effect of every action.
-/

namespace CardanoKeri.Freshness
open Scenarios

/-- The step is refused, for some named reason. -/
def Refused (s : State) (a : Action) : Prop := ∃ r, step s a = .error r

/-- The step is accepted. -/
def Accepts (s : State) (a : Action) : Prop := ∃ s', step s a = .ok s'

/-- The witnesses of the log's current key state. -/
def roster (log : List Event) : List Witness :=
  ((latestEstablishment log).map (·.2.witnesses)).getD []

/-- The distinct witnesses of the current key state that have the whole log. -/
def upToDate (s : State) : List Witness :=
  (roster s.kel).eraseDups.filter (seenBy s.seen · == s.kel.length)

/-! ## 1. The evidence -/

/-- **A held reply is honest or forged** (R3, R10).
Given a reachable state, when a party holds a reply, then either its witness's
key is held by the attacker, or the reply reports the log up to an event the
witness receipted before the reply, that date is not in the future, and the
witness had receipted no later event before the reply (every observation has
its own instant, so "before" is strict): an honest witness can be
behind the log, never ahead of what it receipted, never wrong about it. -/
theorem held_reply_honest_or_forged {s : State} (reach : Reach s) {h : Held}
    (mem : h ∈ s.replies) :
    (∃ n, 0 < n ∧ factsOf (s.kel.take n) = some h.reply.facts ∧
      (∃ e t, s.kel[n - 1]? = some e ∧ (h.reply.witness, t) ∈ e.receipts ∧ t < h.reply.dt) ∧
      (∀ i e t, s.kel[i]? = some e → (h.reply.witness, t) ∈ e.receipts → t < h.reply.dt →
        i < n) ∧
      h.reply.dt ≤ s.now) ∨
      h.reply.witness ∈ s.compromised := by
  sorry

/-- **A minted attestation is backed by distinct listed witnesses** (R3).
Given a reachable state and a token, then its holder holds `count` replies, at
least one, from distinct witnesses of the key state the attestation names,
each agreeing with the attested facts and dated no earlier than the attested
time, and one of them dated exactly at it; the attested key and next key are
those of that key state, and every reply reports its roster and threshold (R9). -/
theorem minted_attestation_witnessed {s : State} (reach : Reach s) {t : Token}
    (mem : t ∈ s.tokens) :
    ∃ ks, stateAt s.kel t.attestation.ee = some ks ∧ ks.key = t.attestation.k ∧
      ks.next = t.attestation.n ∧
    ∃ rs : List Reply, rs.length = t.attestation.count ∧ 0 < rs.length ∧
      (rs.map (·.witness)).Nodup ∧
      (∀ r ∈ rs, (⟨t.holder, r⟩ : Held) ∈ s.replies ∧ r.witness ∈ ks.witnesses ∧
        r.facts.s = t.attestation.s ∧ r.facts.d = t.attestation.d ∧
        r.facts.ee = t.attestation.ee ∧ r.facts.k = t.attestation.k ∧
        r.facts.n = t.attestation.n ∧ r.facts.b = ks.witnesses ∧ r.facts.bt = ks.threshold ∧
        t.attestation.attestedAt ≤ r.dt) ∧
      ∃ r ∈ rs, r.dt = t.attestation.attestedAt := by
  sorry

/-- **No reply is dated after the mint's upper bound** (R3).
Given a mint accepted in a transaction with upper validity bound `u`, then the
chain's time is within it, every reply is dated at most `u`, the new token is
the only change, it is held by the minter, it counts the replies and its
attested time is the oldest reply date. -/
theorem mint_dates_bounded {s s' : State} {p : Party} {u : Time} {rs : List Reply}
    (h : step s (.mint p u rs) = .ok s') :
    s.now + 1 ≤ u ∧ ∃ t, s' = { s with now := s.now + 1, tokens := s.tokens ++ [t] } ∧ t.holder = p ∧
      t.attestation.count = rs.length ∧
      (∀ r ∈ rs, r.dt ≤ u ∧ t.attestation.attestedAt ≤ r.dt) ∧
      ∃ r ∈ rs, r.dt = t.attestation.attestedAt := by
  sorry

/-! ## 2. Consuming as keys -/

/-- **A consumer that requires freshness accepts a retired key only while the
rotation retiring it lacks the outgoing quorum** (R1, R2, R5.1, R10, R11,
principle XIV; stories `leaked-old-key-stale-checkpoint`,
`four-lagging-witnesses`, `rotation-replaces-the-roster`).
Given a reachable state and a recorded spend accepted by a consumer requiring
at least `minCount` witnesses at most `maxAge` old, when `minCount` exceeds
`N - M` plus the compromised witnesses, where `N` is the number of distinct
witnesses the checkpoint's key state lists and `M` the registry's outgoing
quorum for them, then either the signing key was the log's current key at some
time `τ` no later than the spend and no more than `maxAge` before its upper
bound, or the rotation retiring it was suspendable at that bound: made by
then and still without the outgoing quorum then. A suspension claim refuses
the key from its commitment on (R13); before it, the consumer is covered only
as far as the quorum has receipted (R10, R11). The
bound is computable from the checkpoint and the registry alone. -/
theorem fresh_spend_signer_was_current {s : State} (reach : Reach s)
    {acc : Acceptance} (mem : acc ∈ s.accepted) {r : Requirement}
    (requires : acc.consumer.requirement = some r) {p : Party} {signer : Key}
    (keys : acc.use = .keys p signer)
    (bound : (listedAt s acc.checkpoint).length -
        outgoingQuorum s.faultBound (listedAt s acc.checkpoint).length +
        compromisedListed s acc.checkpoint < r.minCount) :
    (∃ τ, acc.upper ≤ τ + r.maxAge ∧ τ ≤ acc.time ∧ keyAt s.kel τ = some signer) ∨
      ∃ i e, nextEstablishment s.kel acc.checkpoint = some i ∧ s.kel[i]? = some e ∧
        e.madeAt ≤ acc.upper - r.maxAge ∧
        jointBy s.kel s.faultBound i (acc.upper - r.maxAge) = false := by
  sorry

/-- **By a time the rotation is jointly confirmed, at most `N - M` witnesses
lag** (principle XIV, R10, R11). Given a reachable state, when the next
establishment event after `cp` had the outgoing quorum `M` of the distinct
witnesses listed at `cp` by time `t`, then at most `N - M` of them had not
receipted it by `t`. -/
theorem joint_rotation_lag_bounded {s : State} (reach : Reach s) {cp i : Seq} {t : Time}
    (est : (stateAt s.kel cp).isSome) (next : nextEstablishment s.kel cp = some i)
    (joint : jointBy s.kel s.faultBound i t = true) :
    behindBy s cp i t ≤
      (listedAt s cp).length - outgoingQuorum s.faultBound (listedAt s cp).length := by
  sorry

/-- **Lagging witnesses satisfy a minimum that does not exceed them** (R10;
story `four-lagging-witnesses`). There is a reachable state where a rotation
that kept a roster of twelve with threshold eight left four witnesses behind,
no witness key is compromised, a consumer requiring four witnesses accepted
the attacker's spend with a key that was not current, using replies all dated
after the rotation was made, and a consumer requiring five refuses the same
spend with the same attestation. -/
theorem lagging_witnesses_satisfy_a_low_minimum :
    ∃ s, Reach s ∧ ∃ acc ∈ s.accepted, ∃ k a, acc.use = .keys .attacker k ∧
      acc.consumer = fourWitnesses ∧ acc.attestation = some a ∧
      keyAt s.kel acc.time ≠ some k ∧ compromisedListed s acc.checkpoint = 0 ∧
      (∃ i e ks ks0, nextEstablishment s.kel acc.checkpoint = some i ∧ s.kel[i]? = some e ∧
        e.madeAt < a.attestedAt ∧ behind s acc.checkpoint i = 4 ∧
        stateAt s.kel acc.checkpoint = some ks0 ∧ stateAt s.kel i = some ks ∧
        ks.witnesses = ks0.witnesses ∧ ks0.witnesses.length = 12 ∧ ks0.threshold = 8 ∧
        ks.threshold = 8) ∧
      step s (.spend fiveWitnesses .attacker k acc.upper (some a)) = .error .tooFewWitnesses := by
  sorry

/-- **A rotation that replaces the roster leaves every listed witness behind**
(R10; story `rotation-replaces-the-roster`). There is a reachable state where
a consumer requiring every witness the checkpoint lists accepted the
attacker's spend with a key that was not current, with no witness key
compromised: the rotation's roster shares no witness with the checkpoint's,
none of the listed witnesses receipted it, and it lacks the outgoing quorum. -/
theorem replaced_roster_satisfies_any_minimum :
    ∃ s, Reach s ∧ ∃ acc ∈ s.accepted, ∃ r k, acc.use = .keys .attacker k ∧
      acc.consumer.requirement = some r ∧ r.minCount = (listedAt s acc.checkpoint).length ∧
      keyAt s.kel acc.time ≠ some k ∧ compromisedListed s acc.checkpoint = 0 ∧
      ∃ i ks, nextEstablishment s.kel acc.checkpoint = some i ∧ stateAt s.kel i = some ks ∧
        (∀ w ∈ listedAt s acc.checkpoint, w ∉ ks.witnesses) ∧
        behind s acc.checkpoint i = (listedAt s acc.checkpoint).length ∧
        jointAt s.kel s.faultBound i = false := by
  sorry

/-- **A leaked old key spends against a consumer that requires no freshness,
and nothing else** (R1, R2; story `leaked-old-key-stale-checkpoint`).
There is a reachable state of an unwilling controller where a consumer
requiring no freshness accepted the attacker's spend with a key that was not
the log's current key at that time, and where the consumer requiring two
witnesses at most 3 old refuses the same spend whatever attestation is
presented. -/
theorem leaked_key_spends_without_freshness :
    ∃ s, Reach s ∧ s.willing = false ∧ ∃ acc ∈ s.accepted, acc.consumer.requirement = none ∧
      ∃ k, acc.use = .keys .attacker k ∧ keyAt s.kel acc.time ≠ some k ∧
      ∀ a, Refused s (.spend strict .attacker k acc.upper a) := by
  sorry

/-- **An unwilling controller's keys sign no spend** (R6).
Given a reachable state of an unwilling controller, when a spend is recorded,
then the attacker submitted it with a leaked key. -/
theorem unwilling_controller_never_spends {s : State} (reach : Reach s)
    (unwilling : s.willing = false) {acc : Acceptance} (mem : acc ∈ s.accepted)
    {p : Party} {k : Key} (keys : acc.use = .keys p k) :
    p = .attacker ∧ k ∈ s.leaked := by
  sorry

/-! ## 3. One attestation, many consumers -/

/-- **One attestation serves consumers with different maximum ages** (R3;
story `one-attestation-two-maximum-ages`).
There is a reachable state with a token whose attestation is accepted by one
consumer and refused as too old by another with the same minimum and a smaller
maximum age, in the same spend. -/
theorem one_attestation_two_maximum_ages :
    ∃ s, Reach s ∧ ∃ t ∈ s.tokens, ∃ c₁ c₂ : Consumer, ∃ p k u,
      c₁.requirement.map (·.minCount) = c₂.requirement.map (·.minCount) ∧
      c₁.requirement.map (·.maxAge) ≠ c₂.requirement.map (·.maxAge) ∧
      Accepts s (.spend c₁ p k u (some t.attestation)) ∧
      step s (.spend c₂ p k u (some t.attestation)) = .error .tooOld := by
  sorry

/-- **Using an attestation consumes nothing** (R3, read as a reference input).
Given an accepted spend, then the tokens, the log, the checkpoint and the time
are unchanged. -/
theorem spend_keeps_tokens {s s' : State} {c : Consumer} {p : Party} {k : Key} {u : Time}
    {a : Option Attestation} (h : step s (.spend c p k u a) = .ok s') :
    s'.tokens = s.tokens ∧ s'.kel = s.kel ∧ s'.checkpoint = s.checkpoint ∧ s'.now = s.now + 1 := by
  sorry

/-- **Anchor consumption consumes nothing either** (R3). -/
theorem consume_keeps_tokens {s s' : State} {c : Consumer} {p : Party} {view : Seq}
    {q : Query} {u : Time} {a : Option Attestation}
    (h : step s (.consume c p view q u a) = .ok s') :
    s'.tokens = s.tokens ∧ s'.kel = s.kel ∧ s'.checkpoint = s.checkpoint ∧ s'.now = s.now + 1 := by
  sorry

/-- **Who holds a token does not matter to a consumer** (R3).
Given any state, when the holders of its tokens are reassigned, then every
spend is accepted or refused exactly as before. -/
theorem spend_ignores_holder (s : State) (f : Token → Party) (c : Consumer) (p : Party)
    (k : Key) (u : Time) (a : Option Attestation) :
    (step s (.spend c p k u a)).toBool =
      (step { s with tokens := s.tokens.map fun t => { t with holder := f t } }
        (.spend c p k u a)).toBool := by
  sorry

/-- **The same for anchor consumption** (R3). -/
theorem consume_ignores_holder (s : State) (f : Token → Party) (c : Consumer) (p : Party)
    (view : Seq) (q : Query) (u : Time) (a : Option Attestation) :
    (step s (.consume c p view q u a)).toBool =
      (step { s with tokens := s.tokens.map fun t => { t with holder := f t } }
        (.consume c p view q u a)).toBool := by
  sorry

/-- **An advance moves the checkpoint forward and leaves the tokens** (R3).
Given an accepted advance to `to`, then the checkpoint is `to`, later than
before, an open suspension claim is refuted with its bond paid to the
advancing party (R12), and nothing else changes. -/
theorem advance_moves_checkpoint {s s' : State} {p : Party} {to : Seq}
    (h : step s (.advance p to) = .ok s') :
    s.checkpoint < to ∧
      s' = { s with now := s.now + 1, checkpoint := to, claim := none, stakeHeld := 0, slashed := s.slashed ++ slashOf p s.claim } := by
  sorry

/-- **An attestation naming another establishment event is refused by every
consumer that requires freshness, as keys** (R3; story
`advance-retires-the-attestation`). -/
theorem mismatched_attestation_refused_by_spend {s : State} {c : Consumer} {r : Requirement}
    (requires : c.requirement = some r) {a : Attestation} (other : a.ee ≠ s.checkpoint)
    (p : Party) (k : Key) (u : Time) : Refused s (.spend c p k u (some a)) := by
  sorry

/-- **The same, as anchors** (R3). -/
theorem mismatched_attestation_refused_by_consume {s : State} {c : Consumer}
    {r : Requirement} (requires : c.requirement = some r) {a : Attestation}
    (other : a.ee ≠ s.checkpoint) (p : Party) (view : Seq) (q : Query) (u : Time) :
    Refused s (.consume c p view q u (some a)) := by
  sorry

/-- **After an advance an attestation that was accepted no longer matches**
(R3; story `advance-retires-the-attestation`).
There are reachable states `s` and a later `s'` where a token is held in both,
a consumer accepted a spend with it in `s`, the checkpoint advanced, and in
`s'` the same consumer refuses every spend presenting it. -/
theorem attestation_stops_matching_after_advance :
    ∃ s s', Reach s ∧ Steps s s' ∧ ∃ t ∈ s.tokens, t ∈ s'.tokens ∧
      ∃ c p k u, Accepts s (.spend c p k u (some t.attestation)) ∧
      s.checkpoint < s'.checkpoint ∧
      ∀ p' k' u', Refused s' (.spend c p' k' u' (some t.attestation)) := by
  sorry

/-! ## 4. Consuming as anchors -/

/-- **Anchored content is accepted only from the genuine log** (R6).
Given a reachable state and a recorded anchor acceptance at `view`, whatever
the consumer requires, then `view` is in the log, at or after the checkpoint
of that acceptance, and the query holds on the log's first `view + 1` events:
staleness can only delay or withhold. -/
theorem accepted_anchor_holds_on_a_prefix {s : State} (reach : Reach s)
    {acc : Acceptance} (mem : acc ∈ s.accepted) {p : Party} {view : Seq} {q : Query}
    (use : acc.use = .anchor p view q) :
    view < s.kel.length ∧ acc.checkpoint ≤ view ∧ q.holds (s.kel.take (view + 1)) = true := by
  sorry

/-- **A consumer comparing the latest event reads the whole log as it stood
within its maximum age** (R5.2, R7; story `establishment-only-misses-the-revocation`).
Given a reachable state and an anchor acceptance at `view` by a consumer that
requires at least `minCount` witnesses at most `maxAge` old and compares the
latest event, when the witnesses listed by the checkpoint's key state at that
acceptance that had not receipted the event after `view` by `maxAge` before the
acceptance's upper bound, plus those whose keys the attacker holds, are fewer than `minCount`, then the presented events are
the whole log as it stood at some `τ` no later than the acceptance and no more
than `maxAge` before its upper bound. -/
theorem fresh_anchor_reads_the_log_within_age {s : State} (reach : Reach s)
    {acc : Acceptance} (mem : acc ∈ s.accepted) {r : Requirement}
    (requires : acc.consumer.requirement = some r)
    (latest : acc.consumer.comparison = .latestEvent) {p : Party} {view : Seq} {q : Query}
    (use : acc.use = .anchor p view q)
    (bound : behindBy s acc.checkpoint (view + 1) (acc.upper - r.maxAge) + compromisedListed s acc.checkpoint <
      r.minCount) :
    ∃ τ, acc.upper ≤ τ + r.maxAge ∧ τ ≤ acc.time ∧ s.kel.take (view + 1) = logAsOf s.kel τ := by
  sorry

/-- **Such a consumer never accepts a credential revoked more than its maximum
age ago** (R7). Same Given; when it accepted a credential as valid, then every
event of the log revoking that credential was made less than `maxAge` before
the acceptance's upper bound. -/
theorem fresh_anchor_never_misses_an_old_revocation {s : State} (reach : Reach s)
    {acc : Acceptance} (mem : acc ∈ s.accepted) {r : Requirement}
    (requires : acc.consumer.requirement = some r)
    (latest : acc.consumer.comparison = .latestEvent) {p : Party} {view : Seq}
    {cr : Credential} (use : acc.use = .anchor p view (.valid cr))
    (bound : behindBy s acc.checkpoint (view + 1) (acc.upper - r.maxAge) + compromisedListed s acc.checkpoint <
      r.minCount) :
    ∀ e ∈ s.kel, Seal.revoke cr ∈ e.seals → acc.upper < e.madeAt + r.maxAge := by
  sorry

/-- **Comparing only the establishment event misses a revocation in an
interaction event** (R7; story `establishment-only-misses-the-revocation`).
There is a reachable state where a consumer requiring freshness and comparing
only the establishment event, with no lagging or compromised witness beyond
its minimum, accepted as valid a credential whose revocation was made more
than its maximum age before the acceptance's upper bound. -/
theorem establishment_comparison_misses_a_revocation :
    ∃ s, Reach s ∧ ∃ acc ∈ s.accepted, ∃ r, acc.consumer.requirement = some r ∧
      acc.consumer.comparison = .establishment ∧
      ∃ p view cr, acc.use = .anchor p view (.valid cr) ∧
      behindBy s acc.checkpoint (view + 1) (acc.upper - r.maxAge) + compromisedListed s acc.checkpoint < r.minCount ∧
      ∃ e ∈ s.kel, Seal.revoke cr ∈ e.seals ∧ e.madeAt + r.maxAge < acc.upper := by
  sorry

/-- **A stale checkpoint starves a delegation made under newer keys** (R6;
story `delegation-refused-before-the-advance`).
Given any state where every event anchoring the delegation of `child` comes
at or after an establishment event later than the checkpoint, then every
consumer refuses that delegation, whatever is presented. -/
theorem stale_checkpoint_starves_a_later_delegation {s : State} {child : Child}
    (after : ∀ i e, s.kel[i]? = some e → Seal.delegate child ∈ e.seals →
      ∃ j, s.checkpoint < j ∧ j ≤ i ∧ (stateAt s.kel j).isSome)
    (c : Consumer) (p : Party) (view : Seq) (u : Time) (a : Option Attestation) :
    Refused s (.consume c p view (.delegated child) u a) := by
  sorry

/-! ## 5. Willing and unwilling, public and private -/

/-- **With public witnesses a hunter advances the checkpoint** (R7, #718;
story `stale-authority-starves-a-delegation`).
Given any state whose witnesses are public and whose checkpoint is not
suspended, when the log has an establishment event later than the checkpoint
and every establishment event up to it is jointly confirmed, then the
hunter's advance to it is accepted; it changes the checkpoint and refutes an
open suspension claim (R12). -/
theorem public_witnesses_let_a_hunter_advance {s : State}
    (pub : s.witnessesPublic = true) (alive : s.suspended = false) {to : Seq}
    (later : s.checkpoint < to) (est : (stateAt s.kel to).isSome)
    (joint : jointlyConfirmed s.kel s.faultBound s.checkpoint to = true) :
    step s (.advance .hunter to) =
      .ok { s with now := s.now + 1, checkpoint := to, claim := none, stakeHeld := 0, slashed := s.slashed ++ slashOf .hunter s.claim } := by
  sorry

/-- **With public witnesses a hunter obtains honest replies** (R7, R10).
Given a reachable state whose witnesses are public, when `w` has receipted
some event, then the hunter's query is accepted and adds `w`'s reply, dated
now and reporting the log up to what `w` has. -/
theorem public_witnesses_answer_a_hunter {s : State} (reach : Reach s)
    (pub : s.witnessesPublic = true) {w : Witness} (has : 0 < seenBy s.seen w) :
    ∃ f, factsOf (s.kel.take (seenBy s.seen w)) = some f ∧
      step s (.query .hunter w) = .ok { s with now := s.now + 1, replies := s.replies ++ [⟨.hunter, ⟨w, s.now + 1, f⟩⟩] } := by
  sorry

/-- **Private witnesses answer no third party** (R7). -/
theorem private_witnesses_answer_no_third_party {s : State}
    (priv : s.witnessesPublic = false) {p : Party} (third : p ≠ .controller) (w : Witness) :
    Refused s (.query p w) := by
  sorry

/-- **An unwilling controller obtains nothing for Cardano** (R7). -/
theorem unwilling_controller_queries_nothing {s : State} (unwilling : s.willing = false)
    (w : Witness) : Refused s (.query .controller w) := by
  sorry

/-- **No freshness without a minted attestation** (R3, R7).
Given a consumer that requires freshness, when it accepts a spend or an anchor,
then the presented attestation is that of a token on chain. -/
theorem fresh_acceptance_needs_a_token {s s' : State} {c : Consumer} {r : Requirement}
    (requires : c.requirement = some r) {a : Option Attestation}
    (h : (∃ p k u, step s (.spend c p k u a) = .ok s') ∨
      (∃ p view q u, step s (.consume c p view q u a) = .ok s')) :
    ∃ t ∈ s.tokens, a = some t.attestation := by
  sorry

/-- **With private witnesses the drag has no bound** (R7; story
`private-witnesses-unbounded-drag`).
For every delay `D` there is a reachable state of an unwilling controller with
private witnesses where a consumer requiring no freshness accepted as valid a
credential whose revocation the log made at least `D` before, the witnesses
having been private throughout, from the revocation to the acceptance. -/
theorem private_witnesses_drag_without_bound (D : Time) :
    ∃ s, Reach s ∧ s.willing = false ∧ s.witnessesPublic = false ∧
      ∃ acc ∈ s.accepted, acc.consumer.requirement = none ∧
      ∃ p view cr, acc.use = .anchor p view (.valid cr) ∧
      ∃ e ∈ s.kel, Seal.revoke cr ∈ e.seals ∧ e.madeAt + D ≤ acc.time ∧
      ∀ t, e.madeAt ≤ t → t ≤ acc.time → publicAt s t = false := by
  sorry

/-- **A willing controller attests with private witnesses** (R4; stories
`one-attestation-two-maximum-ages`, `mint-counts-only-held-replies`).
Given a reachable state of a willing controller whose checkpoint holds the
log's latest establishment event, then it can reach, with no publicity change
and no advance on the way, a mint step by the controller whose supplied reply
list comes from exactly the distinct witnesses of the current key state that
have the whole log, in that order. The mint is accepted; its replies were held
by the controller before it, all report the checkpoint's establishment event
with the same facts, the first is dated at the controller's first step, and
the token it adds is the attestation computed from that very list. The
evidence certified is the evidence counted: the list is the one the mint
received, not a list obtained afterwards. -/
theorem willing_controller_attests_privately {s : State} (reach : Reach s)
    (willing : s.willing = true)
    (current : (latestEstablishment s.kel).map (·.1) = some s.checkpoint)
    (nonempty : upToDate s ≠ []) :
    ∃ sm s' u r rest, Steps s sm ∧ step sm (.mint .controller u (r :: rest)) = .ok s' ∧
      sm.witnessesPublic = s.witnessesPublic ∧ sm.publicity = s.publicity ∧
      sm.checkpoint = s.checkpoint ∧
      (r :: rest).map (·.witness) = upToDate s ∧
      (∀ x ∈ r :: rest, (⟨.controller, x⟩ : Held) ∈ sm.replies ∧ x.facts = r.facts) ∧
      r.facts.ee = s.checkpoint ∧ r.dt = s.now + 1 ∧
      s'.tokens = sm.tokens ++ [⟨attestationOf r rest, .controller⟩] ∧
      (attestationOf r rest).count = (upToDate s).length ∧
      (attestationOf r rest).attestedAt = s.now + 1 := by
  sorry

/-- **The witnesses that receipted the latest event have the whole log**
(R4, R10). Given a reachable state, at least the threshold of the current
roster has the whole log. -/
theorem current_roster_has_enough_up_to_date {s : State} (reach : Reach s) {i : Seq}
    {ks : KeyState} (latest : latestEstablishment s.kel = some (i, ks)) :
    ks.threshold ≤ (upToDate s).length := by
  sorry

/-! ## 5b. The suspension (R11 to R18, principle XIV) -/

/-- **While suspended, no consumer accepts a signature under the checkpoint's
keys, whatever attestation exists** (R11, R16; story
`rotation-replaces-the-roster-suspended`). Given a state whose checkpoint is
suspended, then every spend is refused. -/
theorem no_spend_while_suspended {s : State} (suspended : s.suspended = true) (c : Consumer)
    (p : Party) (k : Key) (u : Time) (a : Option Attestation) :
    Refused s (.spend c p k u a) := by
  sorry

/-- **Nor any anchored content** (R11, R16). Same Given; every anchor
consumption is refused. -/
theorem no_anchor_while_suspended {s : State} (suspended : s.suspended = true) (c : Consumer)
    (p : Party) (view : Seq) (q : Query) (u : Time) (a : Option Attestation) :
    Refused s (.consume c p view q u a) := by
  sorry

/-- **A suspended checkpoint moves only by lifting** (R15). Same Given; every
advance is refused. -/
theorem no_advance_while_suspended {s : State} (suspended : s.suspended = true) (p : Party)
    (to : Seq) : Refused s (.advance p to) := by
  sorry

/-- **Only the quorum receipts lift a suspension** (R15, principle XIV; stories
`late-receipts-lift-the-suspension`, `healthy-checkpoint-lifted-after-settlement`).
Given a reachable suspended state, when an accepted step leaves it unsuspended,
then that step is a lifting by a party, the settled rotation carries the
outgoing quorum, and the checkpoint now stands at that rotation. -/
theorem suspension_lifted_only_by_quorum_receipts {s s' : State} (reach : Reach s)
    (suspended : s.suspended = true) {a : Action} (h : step s a = .ok s')
    (lifted : s'.suspended = false) :
    ∃ p i, a = .lift p ∧ s.settled = some i ∧ jointAt s.kel s.faultBound i = true ∧
      s'.checkpoint = i := by
  sorry

/-- **Late receipts can complete the quorum** (principle XIV: later evidence may
complete a missing quorum; story `late-receipts-lift-the-suspension`). There
are reachable states `s` and a later `s'` where in `s` the checkpoint is
suspended on a rotation that lacks the outgoing quorum, and in `s'` late
receipts have completed it and the suspension is lifted at that rotation. -/
theorem late_receipts_lift_a_suspension :
    ∃ s s', Reach s ∧ Steps s s' ∧ s.suspended = true ∧ ∃ i, s.settled = some i ∧
      jointAt s.kel s.faultBound i = false ∧ s'.suspended = false ∧ s'.checkpoint = i := by
  sorry

/-- **The suspender's stake is held in the checkpoint while its claim is open**
(R18). Given a reachable state, then the checkpoint holds exactly the open
claim's stake, and nothing when no claim is open. -/
theorem stake_held_while_claimed {s : State} (reach : Reach s) :
    s.stakeHeld = ((s.claim.map (·.bond)).getD 0) := by
  sorry

/-- **An unrefuted claim pays the freeze bond and returns the stake to its
suspender** (R16, R17, R18; story `healthy-checkpoint-suspended-without-a-refuter`).
Given an accepted settlement, then the window of the open claim had elapsed,
its suspender is paid the freeze bond `B` and its own stake back, the
checkpoint holds neither, is suspended at the claimed rotation, and nothing
else changes. -/
theorem settlement_pays_the_freeze_bond {s s' : State} {p : Party}
    (h : step s (.settle p) = .ok s') :
    ∃ c, s.claim = some c ∧ c.openedAt + s.window ≤ s.now + 1 ∧
      s' = { s with now := s.now + 1, claim := none, stakeHeld := 0, suspended := true, settled := some c.rotation,
                    bondHeld := false, payouts := s.payouts ++ [(c.suspender, s.freezeBond + c.bond)] } := by
  sorry

/-- **Settlement is enabled once the window has elapsed** (R12; the progress
premise that someone submits it is external). Given a reachable state with an
open claim whose window has elapsed, then any party able to act can settle it. -/
theorem settlement_enabled {s : State} (reach : Reach s) {c : Claim} (open_ : s.claim = some c)
    (elapsed : c.openedAt + s.window ≤ s.now + 1) {p : Party}
    (acting : p = .controller → s.willing = true) : Accepts s (.settle p) := by
  sorry

/-- **Lifting re-posts the freeze bond** (R15, R17; story
`healthy-checkpoint-lifted-after-settlement`). Given a reachable suspended state
whose settled rotation carries the outgoing quorum, when a party able to act
and to obtain the rotation lifts it, then the checkpoint follows the rotation
and is no longer suspended, the party re-posts `B`, and every earlier payout,
slash and token stays as it was. -/
theorem lifting_follows_the_rotation {s : State} (reach : Reach s)
    (suspended : s.suspended = true) {i : Seq} (settled : s.settled = some i)
    (joint : jointAt s.kel s.faultBound i = true) {p : Party}
    (acting : p = .controller → s.willing = true) (obtain : obtains s p (i + 1) = true) :
    step s (.lift p) =
      .ok { s with now := s.now + 1, checkpoint := i, suspended := false, settled := none, bondHeld := true,
                   reposts := s.reposts ++ [(p, s.freezeBond)] } := by
  sorry

/-- **From the moment the rotation is shown, the checkpoint's keys sign for
nobody** (R13; stories `claim-open-keys-refused`,
`rotation-replaces-the-roster-claimed`). Given a state with an open claim,
then every spend is refused, whatever attestation exists. -/
theorem no_spend_while_claimed {s : State} (open_ : s.claim.isSome = true) (c : Consumer)
    (p : Party) (k : Key) (u : Time) (a : Option Attestation) :
    Refused s (.spend c p k u a) := by
  sorry

/-- **The claim decides only the ending** (R13). Given a reachable state with
an open claim, then in every state reached from it the claim is still open, or
the checkpoint is suspended at the claimed rotation, or it stands at or past
the claimed rotation. -/
theorem claim_ends_past_the_rotation_or_suspended {s s' : State} (reach : Reach s) {c : Claim}
    (open_ : s.claim = some c) (later : Steps s s') :
    s'.claim = some c ∨ (s'.suspended = true ∧ s'.settled = some c.rotation) ∨
      c.rotation ≤ s'.checkpoint := by
  sorry

/-- **Only the committed rotation backs a claim** (R11, R12, R18). Given an
accepted claim, then it names the first establishment event after the
checkpoint, whose key is the one the checkpoint committed as next, the claimant
could obtain it, and the claim holds the registry's stake from the claimant in
the checkpoint from this instant. -/
theorem claim_needs_the_committed_rotation {s s' : State} {p : Party} {i : Seq}
    (h : step s (.suspend p i) = .ok s') :
    nextEstablishment s.kel s.checkpoint = some i ∧
      (∃ ks ks', s.checkpointState = some ks ∧ stateAt s.kel i = some ks' ∧ ks'.key = ks.next) ∧
      obtains s p (i + 1) = true ∧
      s' = { s with now := s.now + 1, claim := some ⟨p, i, s.now + 1, s.bond⟩, stakeHeld := s.bond } := by
  sorry

/-- **An open claim always names the committed rotation** (R19 (1): an attacker
without the keys the checkpoint commits as next cannot open one). Given a
reachable state with an open claim, then its rotation is the first
establishment event after the checkpoint and its key is the one the
checkpoint committed as next. -/
theorem open_claim_names_the_committed_rotation {s : State} (reach : Reach s) {c : Claim}
    (open_ : s.claim = some c) :
    nextEstablishment s.kel s.checkpoint = some c.rotation ∧
      ∃ ks ks', s.checkpointState = some ks ∧ stateAt s.kel c.rotation = some ks' ∧
        ks'.key = ks.next := by
  sorry

/-- **A refuted claim never settles** (R19 (3); story
`forged-suspension-never-settles`). Given a reachable state, when a refutation
naming rotation `i` is accepted, then in no state reached afterwards is the
checkpoint suspended at `i`. -/
theorem refuted_claim_never_settles {s s' s'' : State} (reach : Reach s) {p : Party} {i : Seq}
    (refuted : step s (.refute p i) = .ok s') (later : Steps s' s'') :
    s''.settled ≠ some i := by
  sorry

/-- **A claim refuted by an advance never settles** (R19 (3), A-003: an
advance past the claimed rotation is a refutation). Given a reachable state
with an open claim, when an advance is accepted, then in no state reached
afterwards is the checkpoint suspended at the claimed rotation. -/
theorem advanced_claim_never_settles {s s' s'' : State} (reach : Reach s) {c : Claim}
    (open_ : s.claim = some c) {p : Party} {to : Seq}
    (advanced : step s (.advance p to) = .ok s') (later : Steps s' s'') :
    s''.settled ≠ some c.rotation := by
  sorry

/-- **A checkpoint is suspended only by a claim that matured unrefuted** (R12).
Given a step that suspends the checkpoint, then it is a settlement of an open
claim whose window had elapsed, and the suspension names that claim's
rotation. -/
theorem suspension_only_by_settlement {s s' : State} {a : Action}
    (h : step s a = .ok s') (before : s.suspended = false) (after : s'.suspended = true) :
    ∃ p c, a = .settle p ∧ s.claim = some c ∧ c.openedAt + s.window ≤ s.now + 1 ∧
      s'.settled = some c.rotation := by
  sorry

/-- **A KEL that cannot proceed is always suspendable** (R12, completeness).
Given a reachable, unsuspended state with no open claim, when the first
establishment event after the checkpoint lacks the outgoing quorum and some
party able to act can obtain it, then a state in which the checkpoint is
suspended at that rotation is reachable from it. -/
theorem unfollowable_rotation_is_suspendable {s : State} (reach : Reach s)
    (alive : s.suspended = false) (none_open : s.claim = none) {i : Seq}
    (next : nextEstablishment s.kel s.checkpoint = some i)
    (unjoint : jointAt s.kel s.faultBound i = false) {p : Party}
    (acting : p = .controller → s.willing = true) (obtain : obtains s p (i + 1) = true) :
    ∃ s', Steps s s' ∧ s'.suspended = true ∧ s'.settled = some i := by
  sorry

/-- **A committed claim on a rotation that lacks the quorum can always settle**
(R12, completeness after commitment). Given a reachable state with an open
claim on a rotation that lacks the outgoing quorum, when some party can act,
then a state in which the checkpoint is suspended at that rotation is
reachable from it. With the external premise that someone submits the
settlement once the window has elapsed, the claim settles. -/
theorem committed_unfollowable_claim_settles {s : State} (reach : Reach s) {c : Claim}
    (open_ : s.claim = some c) (unjoint : jointAt s.kel s.faultBound c.rotation = false)
    {p : Party} (acting : p = .controller → s.willing = true) :
    ∃ s', Steps s s' ∧ s'.suspended = true ∧ s'.settled = some c.rotation := by
  sorry

/-- **A claim on a rotation that lacks the quorum cannot be refuted** (R12).
Given a reachable state with an open claim on a rotation that lacks the
outgoing quorum, then every accepted step keeps the claim open or settles it
into a suspension at that rotation. -/
theorem unfollowable_claim_stands {s s' : State} (reach : Reach s) {c : Claim}
    (open_ : s.claim = some c) (unjoint : jointAt s.kel s.faultBound c.rotation = false)
    {a : Action} (h : step s a = .ok s') :
    s'.claim = some c ∨ (s'.claim = none ∧ s'.suspended = true ∧ s'.settled = some c.rotation) := by
  sorry

/-- **A refuter saves a checkpoint whose rotation is jointly confirmed, at any
time before settlement** (R12, R15; stories `healthy-checkpoint-claim-refuted`,
`late-refutation-before-settlement`). Given a reachable state with an open
claim on a rotation that carries the outgoing quorum, when a party able to act
and to obtain the rotation refutes naming it, then the refutation is accepted,
whether or not the window has elapsed: the checkpoint advances to the rotation, the
claim is gone, the checkpoint is not suspended, and the claimant's stake is
paid to the refuter. -/
theorem refuter_saves_a_followable_checkpoint {s : State} (reach : Reach s) {c : Claim}
    (open_ : s.claim = some c) (joint : jointAt s.kel s.faultBound c.rotation = true)
    {p : Party} (acting : p = .controller → s.willing = true)
    (obtain : obtains s p (c.rotation + 1) = true) :
    step s (.refute p c.rotation) =
      .ok { s with now := s.now + 1, checkpoint := c.rotation, claim := none, stakeHeld := 0,
                   slashed := s.slashed ++ [⟨c.suspender, p, c.bond⟩] } ∧
      s.suspended = false := by
  sorry

/-- **A refutation names the claimed rotation** (R12, R15). Given an accepted
refutation naming `i`, then an open claim names `i`. -/
theorem refutation_names_the_claim {s s' : State} {p : Party} {i : Seq}
    (h : step s (.refute p i) = .ok s') : ∃ c, s.claim = some c ∧ c.rotation = i := by
  sorry

/-- **A refuted claimant loses its stake to a distinct refuter** (R12, R14;
the deterrence). Given an open claim, when an accepted step by a party other
than the claimant closes it without a suspension, then that step was a
refutation naming the claimed rotation or an advance past it, the claimant's
stake leaves the checkpoint to that party, and no payout goes to the claimant.
A claimant refuting itself only moves its own stake back, paying fees. -/
theorem refuted_claimant_loses_its_stake {s s' : State} {c : Claim} (open_ : s.claim = some c)
    {a : Action} (h : step s a = .ok s') (closed : s'.claim = none)
    (alive : s'.suspended = false) {p : Party} (actor : a = .refute p c.rotation ∨
      ∃ to, a = .advance p to) (distinct : p ≠ c.suspender) :
    s'.slashed = s.slashed ++ [⟨c.suspender, p, c.bond⟩] ∧ s'.payouts = s.payouts ∧
      s'.stakeHeld = 0 := by
  sorry

/-- **Every closing of a claim without a suspension slashes it** (R12). Given
an open claim, when an accepted step closes it without a suspension, then it
was a refutation naming the claimed rotation or an advance, by some party, and
exactly the claim's stake is recorded as paid from its claimant to that
party. -/
theorem refuted_suspender_loses_the_bond {s s' : State} {c : Claim} (open_ : s.claim = some c)
    {a : Action} (h : step s a = .ok s') (closed : s'.claim = none)
    (alive : s'.suspended = false) :
    ∃ p, (a = .refute p c.rotation ∨ ∃ to, a = .advance p to) ∧
      s'.slashed = s.slashed ++ [⟨c.suspender, p, c.bond⟩] := by
  sorry

/-- **A willing controller can always refute a false claim** (R14). Given a
reachable state of a willing controller with an open claim on a jointly
confirmed rotation, then the controller's refutation is accepted whatever the
witnesses' publicity, and pays it the claimant's stake. -/
theorem willing_controller_refutes {s : State} (reach : Reach s) (willing : s.willing = true)
    {c : Claim} (open_ : s.claim = some c) (joint : jointAt s.kel s.faultBound c.rotation = true) :
    ∃ s', step s (.refute .controller c.rotation) = .ok s' ∧ s'.suspended = false ∧
      s'.slashed = s.slashed ++ [⟨c.suspender, .controller, c.bond⟩] := by
  sorry

/-- **Taking down the only endpoint does not silence the controller** (R14;
stories `endpoint-down-no-hunter-refutes`, `endpoint-down-controller-refutes`).
There is a reachable state with the attacker's claim open on a jointly
confirmed rotation and the witnesses private, where the hunter's refutation
is refused as withheld and the controller's is accepted, paying it the stake. -/
theorem controller_refutes_when_the_endpoint_is_down :
    ∃ s, Reach s ∧ s.witnessesPublic = false ∧ ∃ c, s.claim = some c ∧
      c.suspender = .attacker ∧ jointAt s.kel s.faultBound c.rotation = true ∧
      step s (.refute .hunter c.rotation) = .error .withheld ∧
      ∃ s', step s (.refute .controller c.rotation) = .ok s' ∧
        s'.slashed = s.slashed ++ [⟨.attacker, .controller, c.bond⟩] := by
  sorry

/-- **A rotation the registry cannot follow ends in suspension** (R11, R12;
stories `rotation-replaces-the-roster-claimed`, `-suspended`). There are
reachable states `s` and a later `s'` where in `s` the attacker's spend with a
retired key was accepted and the advance to the rotation is refused for want
of joint confirmation, and in `s'` the claim on that rotation has settled, so
the same spend is refused whatever attestation is presented. -/
theorem unfollowable_rotation_ends_in_suspension :
    ∃ s s', Reach s ∧ Steps s s' ∧ ∃ acc ∈ s.accepted, ∃ k i, acc.use = .keys .attacker k ∧
      keyAt s.kel acc.time ≠ some k ∧ nextEstablishment s.kel s.checkpoint = some i ∧
      step s (.advance .hunter i) = .error .notJointlyConfirmed ∧
      s'.suspended = true ∧ s'.settled = some i ∧
      ∀ a, Refused s' (.spend acc.consumer .attacker k acc.upper a) := by
  sorry

/-- **A competitor's claim against a healthy checkpoint is refuted and pays
the refuter** (R12; story `healthy-checkpoint-claim-refuted`). There is a
reachable state where the attacker's claim is open on a jointly confirmed
rotation and the hunter's refutation naming it is accepted, paying the
attacker's stake to the hunter, and the checkpoint stays unsuspended. -/
theorem healthy_claim_refuted_and_slashed :
    ∃ s, Reach s ∧ ∃ c, s.claim = some c ∧ c.suspender = .attacker ∧
      jointAt s.kel s.faultBound c.rotation = true ∧
      ∃ s', step s (.refute .hunter c.rotation) = .ok s' ∧ s'.suspended = false ∧
        s'.slashed = s.slashed ++ [⟨.attacker, .hunter, c.bond⟩] := by
  sorry

/-- **Without a refuter a healthy checkpoint is suspended** (R12, the ground as
worded; story `healthy-checkpoint-suspended-without-a-refuter`). There are
reachable states `s` and a later `s'` where an open claim names a jointly
confirmed rotation and in `s'` that very claim has settled: the checkpoint is
suspended at its rotation. -/
theorem followable_checkpoint_suspended_without_a_refuter :
    ∃ s s', Reach s ∧ Steps s s' ∧ ∃ c, s.claim = some c ∧
      jointAt s.kel s.faultBound c.rotation = true ∧ s'.suspended = true ∧
      s'.settled = some c.rotation := by
  sorry

/-! ## 6. Inversions

The success theorems (`*_ok_iff`) give every guard and the exact effect of each
action. The refusal theorems (`*_refusals`) bind each guard, in the order the
machine checks it, to its named refusal: when the earlier guards pass and this
one fails, the step returns exactly that refusal. -/

/-- The party may act: an unwilling controller never acts for Cardano. -/
def Acts (s : State) (p : Party) : Prop := p = .controller → s.willing = true

theorem fresh_ok_iff {s : State} {c : Consumer} {u : Time} {a : Option Attestation}
    {latest : Attestation → Bool} :
    fresh s c u a latest = .ok () ↔
      c.requirement = none ∨
      ∃ r att ks, c.requirement = some r ∧ a = some att ∧
        (∃ t ∈ s.tokens, t.attestation = att) ∧ s.checkpointState = some ks ∧
        att.namesState s.checkpoint ks = true ∧ latest att = true ∧
        r.minCount ≤ att.count ∧ u ≤ att.attestedAt + r.maxAge := by
  unfold fresh
  cases hr : c.requirement with
  | none => simp [pure, Except.pure]
  | some r =>
    cases a with
    | none => simp [bind, Except.bind]
    | some att =>
      simp only [bind, Except.bind, pure, Except.pure]
      repeat' split
      all_goals simp_all [List.any_eq_true]
      all_goals first
        | omega
        | (exact absurd ‹_ ≤ _› (Nat.not_le.mpr ‹_ < _›))
        | (intro h; first | (obtain ⟨t, ht, he⟩ := h; simp_all) | simp_all)
        | (constructor <;> intro h <;> simp_all)

theorem fresh_refusals {s : State} {c : Consumer} {u : Time} {latest : Attestation → Bool}
    {r : Requirement} (requires : c.requirement = some r) :
    fresh s c u none latest = .error .noAttestation ∧
    (∀ att, (∀ t ∈ s.tokens, t.attestation ≠ att) →
      fresh s c u (some att) latest = .error .notMinted) ∧
    (∀ att, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = none →
      fresh s c u (some att) latest = .error .notCheckpointState) ∧
    (∀ att ks, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = some ks →
      att.namesState s.checkpoint ks = false →
      fresh s c u (some att) latest = .error .notCheckpointState) ∧
    (∀ att ks, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = some ks →
      att.namesState s.checkpoint ks = true → latest att = false →
      fresh s c u (some att) latest = .error .notLatestEvent) ∧
    (∀ att ks, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = some ks →
      att.namesState s.checkpoint ks = true → latest att = true → att.count < r.minCount →
      fresh s c u (some att) latest = .error .tooFewWitnesses) ∧
    (∀ att ks, (∃ t ∈ s.tokens, t.attestation = att) → s.checkpointState = some ks →
      att.namesState s.checkpoint ks = true → latest att = true → r.minCount ≤ att.count →
      att.attestedAt + r.maxAge < u →
      fresh s c u (some att) latest = .error .tooOld) := by
  unfold fresh
  simp only [requires, bind, Except.bind, pure, Except.pure]
  refine ⟨?_, fun att h => ?_, fun att h hk => ?_, fun att ks h hk h2 => ?_,
    fun att ks h hk h2 h3 => ?_, fun att ks h hk h2 h3 h4 => ?_, fun att ks h hk h2 h3 h4 h5 => ?_⟩
  all_goals (repeat' split) <;> (try simp_all [List.any_eq_true])
  all_goals first
    | rfl
    | exact rfl
    | (simp only [throw, throwThe, MonadExceptOf.throw]; rfl)
    | omega
    | (exact absurd ‹_ ≤ _› (Nat.not_le.mpr ‹_ < _›))
    | (obtain ⟨t, ht, he⟩ := h; simp_all)
    | (exfalso; obtain ⟨t, ht, he⟩ := ‹∃ t, t ∈ s.tokens ∧ t.attestation = _›; exact h t ht he)
    | skip

theorem acceptedBy_ok_iff {ks : KeyState} {rs : List Witness} :
    acceptedBy ks rs = .ok () ↔
      (∀ w ∈ rs, w ∈ ks.witnesses) ∧ rs.Nodup ∧ ks.threshold ≤ rs.length := by
  unfold acceptedBy
  simp only [bind, Except.bind, pure, Except.pure]
  repeat' split
  all_goals simp_all [List.all_eq_true]
  all_goals (intro hall; rename_i hex; obtain ⟨w, hw, hn⟩ := hex; exact absurd (hall w hw) (by simp_all))

theorem acceptedBy_refusals {ks : KeyState} {rs : List Witness} :
    ((∃ w ∈ rs, w ∉ ks.witnesses) → acceptedBy ks rs = .error .unlistedReceipt) ∧
    ((∀ w ∈ rs, w ∈ ks.witnesses) → ¬ rs.Nodup → acceptedBy ks rs = .error .duplicateReceipt) ∧
    ((∀ w ∈ rs, w ∈ ks.witnesses) → rs.Nodup → rs.length < ks.threshold →
      acceptedBy ks rs = .error .underReceipted) := by
  unfold acceptedBy
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_⟩ <;> simp only [bind, Except.bind, pure, Except.pure]
  all_goals (repeat' split) <;> simp_all [List.all_eq_true] <;> first | rfl | (exact absurd ‹_ ≤ _› (Nat.not_le.mpr ‹_ < _›)) | (exfalso; obtain ⟨w, hw, hn⟩ := h; exact hn (by simp_all))

theorem rotationAcceptedBy_ok_iff {prev new : KeyState} {rs : List Witness} :
    rotationAcceptedBy prev new rs = .ok () ↔
      (∀ w ∈ rs, w ∈ prev.witnesses ∨ w ∈ new.witnesses) ∧ rs.Nodup ∧
      new.threshold ≤ (rs.filter new.witnesses.contains).length := by
  unfold rotationAcceptedBy
  simp only [bind, Except.bind, pure, Except.pure]
  repeat' split
  all_goals simp_all [List.all_eq_true]
  all_goals (intro hall; rename_i hex; obtain ⟨w, hw, hn⟩ := hex; exact absurd (hall w hw) (by simp_all))

theorem rotationAcceptedBy_refusals {prev new : KeyState} {rs : List Witness} :
    ((∃ w ∈ rs, w ∉ prev.witnesses ∧ w ∉ new.witnesses) →
      rotationAcceptedBy prev new rs = .error .unlistedReceipt) ∧
    ((∀ w ∈ rs, w ∈ prev.witnesses ∨ w ∈ new.witnesses) → ¬ rs.Nodup →
      rotationAcceptedBy prev new rs = .error .duplicateReceipt) ∧
    ((∀ w ∈ rs, w ∈ prev.witnesses ∨ w ∈ new.witnesses) → rs.Nodup →
      (rs.filter new.witnesses.contains).length < new.threshold →
      rotationAcceptedBy prev new rs = .error .underReceipted) := by
  unfold rotationAcceptedBy
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_⟩ <;> simp only [bind, Except.bind, pure, Except.pure]
  all_goals (repeat' split) <;> simp_all [List.all_eq_true] <;> first | rfl | (exact absurd ‹_ ≤ _› (Nat.not_le.mpr ‹_ < _›)) | (exfalso; obtain ⟨w, hw, hn1, hn2⟩ := h; have := ‹∀ x, x ∈ rs → _› w hw; simp_all)

theorem tick_ok_iff {s s' : State} {d : Time} :
    step s (.tick d) = .ok s' ↔ s' = { s with now := s.now + d } := by
  simp [step, pure, Except.pure, eq_comm]

theorem tick_never_refused (s : State) (d : Time) (r : Refusal) :
    step s (.tick d) ≠ .error r := by
  intro h; simp [step, pure, Except.pure] at h

theorem rotate_ok_iff {s s' : State} {said : Digest} {next : Key} {ws : List Witness}
    {bt : Nat} {rs : List Witness} :
    step s (.rotate said next ws bt rs) = .ok s' ↔
      ∃ i ks, latestEstablishment s.kel = some (i, ks) ∧
        (s.kel.any (·.said == said)) = false ∧
        rotationAcceptedBy ks ⟨ks.next, next, ws, bt⟩ rs = .ok () ∧
        s' = { s with now := s.now + 1,
                      kel := s.kel ++ [⟨said, s.now + 1, .establishment ⟨ks.next, next, ws, bt⟩,
                        rs.map (·, s.now + 1)⟩],
                      seen := receive s.seen rs (s.kel.length + 1) } := by
  cases hl : latestEstablishment s.kel with
  | none => simp [step, hl, bind, Except.bind]
  | some p =>
    obtain ⟨i, ks⟩ := p
    cases hs : s.kel.any (·.said == said) <;>
      cases ha : rotationAcceptedBy ks ⟨ks.next, next, ws, bt⟩ rs <;>
      simp [step, append, hl, hs, ha, bind, Except.bind, pure, Except.pure]
    all_goals first
      | exact ⟨fun h => h.symm, fun h => h.symm⟩
      | (constructor
         · intro h; exact ⟨i, ks, ⟨rfl, rfl⟩, ha, h.symm⟩
         · intro h; obtain ⟨_, _, ⟨rfl, rfl⟩, _, h⟩ := h; exact h.symm)

theorem rotate_refusals {s : State} {said : Digest} {next : Key} {ws : List Witness}
    {bt : Nat} {rs : List Witness} :
    (latestEstablishment s.kel = none →
      step s (.rotate said next ws bt rs) = .error .notPreRotated) ∧
    (∀ i ks, latestEstablishment s.kel = some (i, ks) → (s.kel.any (·.said == said)) = true →
      step s (.rotate said next ws bt rs) = .error .saidReused) ∧
    (∀ i ks r, latestEstablishment s.kel = some (i, ks) → (s.kel.any (·.said == said)) = false →
      rotationAcceptedBy ks ⟨ks.next, next, ws, bt⟩ rs = .error r →
      step s (.rotate said next ws bt rs) = .error r) := by
  refine ⟨fun h => ?_, fun i ks h1 h2 => ?_, fun i ks r h1 h2 h3 => ?_⟩ <;>
    simp_all [step, append, bind, Except.bind, pure, Except.pure] <;> rfl

theorem interact_ok_iff {s s' : State} {said : Digest} {seals : List Seal} {rs : List Witness} :
    step s (.interact said seals rs) = .ok s' ↔
      ∃ i ks, latestEstablishment s.kel = some (i, ks) ∧
        (s.kel.any (·.said == said)) = false ∧ acceptedBy ks rs = .ok () ∧
        s' = { s with now := s.now + 1,
                      kel := s.kel ++ [⟨said, s.now + 1, .interaction seals, rs.map (·, s.now + 1)⟩],
                      seen := receive s.seen rs (s.kel.length + 1) } := by
  cases hl : latestEstablishment s.kel with
  | none => simp [step, hl, bind, Except.bind]
  | some p =>
    obtain ⟨i, ks⟩ := p
    cases hs : s.kel.any (·.said == said) <;>
      cases ha : acceptedBy ks rs <;>
      simp [step, append, hl, hs, ha, bind, Except.bind, pure, Except.pure]
    all_goals first
      | exact ⟨fun h => h.symm, fun h => h.symm⟩
      | (constructor
         · intro h; first | exact ⟨i, ks, ⟨rfl, rfl⟩, ha, h.symm⟩ | exact ⟨i, ks, ⟨rfl, rfl⟩, ha⟩
         · intro h; obtain ⟨_, _, ⟨rfl, rfl⟩, _, h⟩ := h; exact h.symm)

theorem interact_refusals {s : State} {said : Digest} {seals : List Seal} {rs : List Witness} :
    (latestEstablishment s.kel = none →
      step s (.interact said seals rs) = .error .notPreRotated) ∧
    (∀ i ks, latestEstablishment s.kel = some (i, ks) → (s.kel.any (·.said == said)) = true →
      step s (.interact said seals rs) = .error .saidReused) ∧
    (∀ i ks r, latestEstablishment s.kel = some (i, ks) → (s.kel.any (·.said == said)) = false →
      acceptedBy ks rs = .error r → step s (.interact said seals rs) = .error r) := by
  refine ⟨fun h => ?_, fun i ks h1 h2 => ?_, fun i ks r h1 h2 h3 => ?_⟩ <;>
    simp_all [step, append, bind, Except.bind, pure, Except.pure] <;> rfl

theorem receipt_ok_iff {s s' : State} {i : Seq} {ws : List Witness} :
    step s (.receipt i ws) = .ok s' ↔
      ∃ e, s.kel[i]? = some e ∧ (∀ w ∈ ws, w ∈ receiptRoster s.kel i) ∧ ws.Nodup ∧
        (∀ w ∈ ws, w ∉ e.receiptors) ∧
        s' = { s with now := s.now + 1, kel := s.kel.set i { e with receipts := e.receipts ++ ws.map (·, s.now + 1) },
                      seen := receive s.seen ws (i + 1) } := by
  cases he : s.kel[i]? with
  | none => simp [step, he, bind, Except.bind]
  | some e =>
    by_cases h1 : ∀ w ∈ ws, w ∈ receiptRoster s.kel i <;>
      by_cases h2 : ws.Nodup <;> by_cases h3 : ∀ w ∈ ws, w ∉ e.receiptors <;>
      simp [step, he, h1, h2, h3, bind, Except.bind, pure, Except.pure, List.all_eq_true]
    all_goals (try rw [if_pos h1]) <;> (try rw [if_pos h3]) <;> (try rw [if_neg h3]) <;> first | (constructor <;> intro h <;> simp_all) | simp

theorem receipt_refusals {s : State} {i : Seq} {ws : List Witness} :
    (s.kel[i]? = none → step s (.receipt i ws) = .error .eventNotInLog) ∧
    (∀ e, s.kel[i]? = some e → (∃ w ∈ ws, w ∉ receiptRoster s.kel i) →
      step s (.receipt i ws) = .error .unlistedReceipt) ∧
    (∀ e, s.kel[i]? = some e → (∀ w ∈ ws, w ∈ receiptRoster s.kel i) →
      (¬ ws.Nodup ∨ ∃ w ∈ ws, w ∈ e.receiptors) →
      step s (.receipt i ws) = .error .duplicateReceipt) := by
  refine ⟨fun h => ?_, fun e h1 h2 => ?_, fun e h1 h2 h3 => ?_⟩
  · simp [step, h, bind, Except.bind]; rfl
  · obtain ⟨w, hw, hn⟩ := h2
    have : ¬ ∀ w ∈ ws, w ∈ receiptRoster s.kel i := fun hall => hn (hall w hw)
    simp [step, h1, bind, Except.bind, List.all_eq_true, this]
  · have hall : ∀ w ∈ ws, w ∈ receiptRoster s.kel i := h2
    have : ¬ (ws.Nodup ∧ ∀ w ∈ ws, w ∉ e.receiptors) := by
      rintro ⟨hn, hr⟩; rcases h3 with h3 | ⟨w, hw, hw'⟩
      · exact h3 hn
      · exact hr w hw hw'
    simp [step, h1, bind, Except.bind, List.all_eq_true, hall, pure, Except.pure] at this ⊢
    first | rfl | (split <;> simp_all) | simp_all

theorem serve_ok_iff {s s' : State} {n : Nat} :
    step s (.serve n) = .ok s' ↔ n ≤ s.kel.length ∧ s' = { s with served := n } := by
  unfold step; by_cases h : n ≤ s.kel.length <;> simp [h, pure, Except.pure, bind, Except.bind, eq_comm]

theorem serve_refusals {s : State} {n : Nat} (beyond : s.kel.length < n) :
    step s (.serve n) = .error .servedBeyondLog := by
  unfold step; have : ¬ n ≤ s.kel.length := by omega
  simp [this, bind, Except.bind]

theorem setPublic_ok_iff {s s' : State} {b : Bool} :
    step s (.setPublic b) = .ok s' ↔
      s' = { s with now := s.now + 1, witnessesPublic := b, publicity := s.publicity ++ [(s.now + 1, b)] } := by
  simp [step, State.next, pure, Except.pure, eq_comm]

theorem setPublic_never_refused (s : State) (b : Bool) (r : Refusal) :
    step s (.setPublic b) ≠ .error r := by
  intro h; simp [step, State.next, pure, Except.pure] at h

theorem leak_ok_iff {s s' : State} {k : Key} :
    step s (.leak k) = .ok s' ↔
      (∃ e ∈ s.kel, (e.keyState?.map (·.key)) = some k) ∧
      s' = { s with leaked := s.leaked ++ [k] } := by
  simp only [step, bind, Except.bind, pure, Except.pure]; split <;> rename_i h <;>
    simp_all [List.any_eq_true, @eq_comm _ s']
  intro x hx y hy hk; exact absurd hk (h x hx y hy)

theorem leak_refusals {s : State} {k : Key}
    (absent : ∀ e ∈ s.kel, (e.keyState?.map (·.key)) ≠ some k) :
    step s (.leak k) = .error .keyNotInLog := by
  have h : s.kel.any (fun e => (e.keyState?.map (·.key)) == some k) = false := by
    simpa [List.any_eq_false] using absent
  simp [step, h, bind, Except.bind]

theorem compromise_ok_iff {s s' : State} {w : Witness} :
    step s (.compromise w) = .ok s' ↔ s' = { s with compromised := s.compromised ++ [w] } := by
  simp [step, pure, Except.pure, eq_comm]

theorem compromise_never_refused (s : State) (w : Witness) (r : Refusal) :
    step s (.compromise w) ≠ .error r := by
  intro h; simp [step, pure, Except.pure] at h

theorem query_ok_iff {s s' : State} {p : Party} {w : Witness} :
    step s (.query p w) = .ok s' ↔
      Acts s p ∧ (p = .controller ∨ s.witnessesPublic = true) ∧
      ∃ f, factsOf (s.kel.take (seenBy s.seen w)) = some f ∧
        s' = { s with now := s.now + 1, replies := s.replies ++ [⟨p, ⟨w, s.now + 1, f⟩⟩] } := by
  cases p <;> cases hw : s.willing <;> cases hp : s.witnessesPublic <;>
    cases hf : factsOf (s.kel.take (seenBy s.seen w)) <;>
    simp [step, State.next, acts, Acts, hw, hp, hf, pure, Except.pure, bind, Except.bind] <;>
    (try constructor) <;> (try intro h) <;> (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> simp_all

theorem query_refusals {s : State} {p : Party} {w : Witness} :
    (¬ Acts s p → step s (.query p w) = .error .unwillingController) ∧
    (Acts s p → p ≠ .controller → s.witnessesPublic = false →
      step s (.query p w) = .error .privateWitnesses) ∧
    (Acts s p → (p = .controller ∨ s.witnessesPublic = true) →
      factsOf (s.kel.take (seenBy s.seen w)) = none →
      step s (.query p w) = .error .witnessHasNoLog) := by
  refine ⟨fun h => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, State.next, acts, pure, Except.pure, bind, Except.bind] <;> rfl

theorem forge_ok_iff {s s' : State} {w : Witness} {dt : Time} {f : Facts} :
    step s (.forge w dt f) = .ok s' ↔
      w ∈ s.compromised ∧ s' = { s with replies := s.replies ++ [⟨.attacker, ⟨w, dt, f⟩⟩] } := by
  by_cases h : w ∈ s.compromised <;> simp [step, h, pure, Except.pure, bind, Except.bind, eq_comm]

theorem forge_refusals {s : State} {w : Witness} {dt : Time} {f : Facts}
    (honest : w ∉ s.compromised) : step s (.forge w dt f) = .error .witnessNotCompromised := by
  simp [step, honest, bind, Except.bind]

theorem advance_ok_iff {s s' : State} {p : Party} {to : Seq} :
    step s (.advance p to) = .ok s' ↔
      Acts s p ∧ s.suspended = false ∧ s.checkpoint < to ∧
      (stateAt s.kel to).isSome ∧ jointlyConfirmed s.kel s.faultBound s.checkpoint to = true ∧
      obtains s p (to + 1) = true ∧
      s' = { s with now := s.now + 1, checkpoint := to, claim := none, stakeHeld := 0,
                    slashed := s.slashed ++ slashOf p s.claim } := by
  cases p <;> cases hw : s.willing <;> cases hs : s.suspended <;>
    simp [step, acts, Acts, hw, hs, pure, Except.pure, bind, Except.bind] <;>
    (try split) <;> (try split) <;> (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;>
    (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> (try simp_all)

theorem advance_refusals {s : State} {p : Party} {to : Seq} :
    (¬ Acts s p → step s (.advance p to) = .error .unwillingController) ∧
    (Acts s p → s.suspended = true → step s (.advance p to) = .error .suspendedCheckpoint) ∧
    (Acts s p → s.suspended = false → ¬ (s.checkpoint < to ∧ (stateAt s.kel to).isSome) →
      step s (.advance p to) = .error .notLaterEstablishment) ∧
    (Acts s p → s.suspended = false → s.checkpoint < to → (stateAt s.kel to).isSome →
      jointlyConfirmed s.kel s.faultBound s.checkpoint to = false →
      step s (.advance p to) = .error .notJointlyConfirmed) ∧
    (Acts s p → s.suspended = false → s.checkpoint < to → (stateAt s.kel to).isSome →
      jointlyConfirmed s.kel s.faultBound s.checkpoint to = true → obtains s p (to + 1) = false →
      step s (.advance p to) = .error .withheld) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 h5 => ?_,
      fun h1 h2 h3 h4 h5 h6 => ?_⟩ <;> cases p <;> simp_all [Acts, step, acts, pure, Except.pure, bind, Except.bind] <;> rfl

theorem suspend_ok_iff {s s' : State} {p : Party} {i : Seq} :
    step s (.suspend p i) = .ok s' ↔
      Acts s p ∧ s.suspended = false ∧ s.claim = none ∧
      nextEstablishment s.kel s.checkpoint = some i ∧
      (∃ ks ks', s.checkpointState = some ks ∧ stateAt s.kel i = some ks' ∧ ks'.key = ks.next) ∧
      obtains s p (i + 1) = true ∧
      s' = { s with now := s.now + 1, claim := some ⟨p, i, s.now + 1, s.bond⟩, stakeHeld := s.bond } := by
  cases p <;> cases hw : s.willing <;> cases hs : s.suspended <;> cases hc : s.claim <;>
    cases hn : nextEstablishment s.kel s.checkpoint <;> cases hk : s.checkpointState <;>
    simp [step, acts, Acts, hw, hs, hc, hn, hk, pure, Except.pure, bind, Except.bind] <;>
    (try split) <;> (try split) <;> (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;>
    (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> (try simp_all)

theorem suspend_refusals {s : State} {p : Party} {i : Seq} :
    (¬ Acts s p → step s (.suspend p i) = .error .unwillingController) ∧
    (Acts s p → s.suspended = true → step s (.suspend p i) = .error .suspendedCheckpoint) ∧
    (Acts s p → s.suspended = false → s.claim.isSome = true →
      step s (.suspend p i) = .error .claimOpen) ∧
    (Acts s p → s.suspended = false → s.claim = none →
      nextEstablishment s.kel s.checkpoint ≠ some i →
      step s (.suspend p i) = .error .notFollowingRotation) ∧
    (Acts s p → s.suspended = false → s.claim = none →
      nextEstablishment s.kel s.checkpoint = some i → s.checkpointState = none →
      step s (.suspend p i) = .error .notFollowingRotation) ∧
    (∀ ks, Acts s p → s.suspended = false → s.claim = none →
      nextEstablishment s.kel s.checkpoint = some i → s.checkpointState = some ks →
      (stateAt s.kel i).map (·.key) ≠ some ks.next →
      step s (.suspend p i) = .error .notCommittedKeys) ∧
    (∀ ks, Acts s p → s.suspended = false → s.claim = none →
      nextEstablishment s.kel s.checkpoint = some i → s.checkpointState = some ks →
      (stateAt s.kel i).map (·.key) = some ks.next → obtains s p (i + 1) = false →
      step s (.suspend p i) = .error .withheld) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 => ?_,
      fun h1 h2 h3 h4 h5 => ?_, fun ks h1 h2 h3 h4 h5 h6 => ?_, fun ks h1 h2 h3 h4 h5 h6 h7 => ?_⟩ <;>
    cases p <;> simp_all [Acts, step, acts, pure, Except.pure, bind, Except.bind] <;> rfl

theorem refute_ok_iff {s s' : State} {p : Party} {i : Seq} :
    step s (.refute p i) = .ok s' ↔
      Acts s p ∧
      ∃ c, s.claim = some c ∧ c.rotation = i ∧ jointAt s.kel s.faultBound i = true ∧
        obtains s p (i + 1) = true ∧
        s' = { s with now := s.now + 1, checkpoint := i, claim := none, stakeHeld := 0,
                      slashed := s.slashed ++ [⟨c.suspender, p, c.bond⟩] } := by
  cases p <;> cases hw : s.willing <;> cases hc : s.claim <;>
    simp [step, acts, Acts, hw, hc, pure, Except.pure, bind, Except.bind, slashOf] <;>
    (try split) <;> (try split) <;> (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;>
    (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> (try simp_all)

theorem refute_refusals {s : State} {p : Party} {i : Seq} :
    (¬ Acts s p → step s (.refute p i) = .error .unwillingController) ∧
    (Acts s p → s.claim = none → step s (.refute p i) = .error .noClaim) ∧
    (∀ c, Acts s p → s.claim = some c → c.rotation ≠ i →
      step s (.refute p i) = .error .notClaimedRotation) ∧
    (∀ c, Acts s p → s.claim = some c → c.rotation = i → jointAt s.kel s.faultBound i = false →
      step s (.refute p i) = .error .notJointlyConfirmed) ∧
    (∀ c, Acts s p → s.claim = some c → c.rotation = i → jointAt s.kel s.faultBound i = true →
      obtains s p (i + 1) = false → step s (.refute p i) = .error .withheld) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun c h1 h2 h3 => ?_, fun c h1 h2 h3 h4 => ?_,
      fun c h1 h2 h3 h4 h5 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, acts, pure, Except.pure, bind, Except.bind, @eq_comm _ i] <;> rfl

theorem settle_ok_iff {s s' : State} {p : Party} :
    step s (.settle p) = .ok s' ↔
      Acts s p ∧
      ∃ c, s.claim = some c ∧ c.openedAt + s.window ≤ s.now + 1 ∧
        s' = { s with now := s.now + 1, claim := none, stakeHeld := 0, suspended := true, settled := some c.rotation,
                      bondHeld := false, payouts := s.payouts ++ [(c.suspender, s.freezeBond + c.bond)] } := by
  cases p <;> cases hw : s.willing <;> cases hc : s.claim <;>
    simp [step, State.next, acts, Acts, hw, hc, pure, Except.pure, bind, Except.bind] <;>
    (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;> (try (subst h; rfl)) <;>
    (try (cases h; rfl)) <;> (try omega) <;> (try simp_all)
  all_goals (exfalso; exact Nat.lt_irrefl _ (Nat.lt_of_lt_of_le ‹_ < _› ‹_ ≤ _›))

theorem settle_refusals {s : State} {p : Party} :
    (¬ Acts s p → step s (.settle p) = .error .unwillingController) ∧
    (Acts s p → s.claim = none → step s (.settle p) = .error .noClaim) ∧
    (∀ c, Acts s p → s.claim = some c → s.now + 1 < c.openedAt + s.window →
      step s (.settle p) = .error .windowOpen) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun c h1 h2 h3 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, State.next, acts, pure, Except.pure, bind, Except.bind] <;> (try omega) <;> rfl

theorem lift_ok_iff {s s' : State} {p : Party} :
    step s (.lift p) = .ok s' ↔
      Acts s p ∧ s.suspended = true ∧
      ∃ i, s.settled = some i ∧ jointAt s.kel s.faultBound i = true ∧
        obtains s p (i + 1) = true ∧
        s' = { s with now := s.now + 1, checkpoint := i, suspended := false, settled := none, bondHeld := true,
                      reposts := s.reposts ++ [(p, s.freezeBond)] } := by
  cases p <;> cases hw : s.willing <;> cases hs : s.suspended <;> cases hi : s.settled <;>
    simp [step, acts, Acts, hw, hs, hi, pure, Except.pure, bind, Except.bind] <;>
    (try split) <;> (try split) <;> simp_all <;> (try constructor) <;> (try intro h) <;>
    (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> (try simp_all)

theorem lift_refusals {s : State} {p : Party} :
    (¬ Acts s p → step s (.lift p) = .error .unwillingController) ∧
    (Acts s p → s.suspended = false → step s (.lift p) = .error .notSuspended) ∧
    (Acts s p → s.suspended = true → s.settled = none → step s (.lift p) = .error .notSuspended) ∧
    (∀ i, Acts s p → s.suspended = true → s.settled = some i →
      jointAt s.kel s.faultBound i = false → step s (.lift p) = .error .notJointlyConfirmed) ∧
    (∀ i, Acts s p → s.suspended = true → s.settled = some i →
      jointAt s.kel s.faultBound i = true → obtains s p (i + 1) = false →
      step s (.lift p) = .error .withheld) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun i h1 h2 h3 h4 => ?_,
      fun i h1 h2 h3 h4 h5 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, acts, pure, Except.pure, bind, Except.bind] <;> rfl

theorem mint_ok_iff {s s' : State} {p : Party} {u : Time} {rs : List Reply} :
    step s (.mint p u rs) = .ok s' ↔
      Acts s p ∧ s.now + 1 ≤ u ∧
      ∃ r rest ks, rs = r :: rest ∧ (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) ∧
        (rs.map (·.witness)).Nodup ∧ s.checkpointState = some ks ∧
        (∀ x ∈ rs, x.witness ∈ ks.witnesses) ∧ (∀ x ∈ rs, x.facts = r.facts) ∧
        r.facts.ee = s.checkpoint ∧ r.facts.k = ks.key ∧ r.facts.n = ks.next ∧
        r.facts.b = ks.witnesses ∧ r.facts.bt = ks.threshold ∧
        (∀ x ∈ rs, x.dt ≤ u) ∧
        s' = { s with now := s.now + 1, tokens := s.tokens ++
          [⟨⟨r.facts.s, r.facts.d, r.facts.ee, r.facts.k, r.facts.n, oldest r rest, rs.length⟩, p⟩] } := by
  constructor
  · intro h
    simp only [step, acts, bind, Except.bind, pure, Except.pure] at h
    repeat' (split at h)
    all_goals (first | (simp at h; done) | skip)
    all_goals (injection h with h; subst h)
    all_goals (refine ⟨by cases p <;> simp_all [Acts], by simp_all, ?_⟩)
    all_goals (rename_i r rest hheld hnd _ ks hks hw hf hcp hdt)
    simp only [Bool.and_eq_true, beq_iff_eq] at hcp
    obtain ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩ := hcp
    refine ⟨r, rest, ks, rfl, by simpa using hheld, hnd, hks, by simpa using hw, by simpa using hf,
      h1, h2, h3, h4, h5, by simpa using hdt, ?_⟩
    simp [attestationOf]
  · rintro ⟨hA, hu, r, rest, ks, rfl, hheld, hnd, hks, hw, hf, h1, h2, h3, h4, h5, hdt, rfl⟩
    simp [step, acts_ok (s := s.next) hA, hu, hnd, hks, hheld, hw, hf, h1, h2, h3, h4, h5, hdt,
      attestationOf, bind, Except.bind, pure, Except.pure]
    rw [if_pos (fun x hx => hheld x (List.mem_cons_of_mem _ hx)), if_pos (by simpa using hnd),
      if_pos (fun x hx => hw x (List.mem_cons_of_mem _ hx)), if_pos (fun x hx => hf x (List.mem_cons_of_mem _ hx)),
      if_pos (fun x hx => hdt x (List.mem_cons_of_mem _ hx))]

theorem mint_refusals {s : State} {p : Party} {u : Time} {rs : List Reply} :
    (¬ Acts s p → step s (.mint p u rs) = .error .unwillingController) ∧
    (Acts s p → u < s.now + 1 → step s (.mint p u rs) = .error .expiredValidity) ∧
    (Acts s p → s.now + 1 ≤ u → rs = [] → step s (.mint p u rs) = .error .noReplies) ∧
    (Acts s p → s.now + 1 ≤ u → rs ≠ [] → (∃ x ∈ rs, (⟨p, x⟩ : Held) ∉ s.replies) →
      step s (.mint p u rs) = .error .replyNotHeld) ∧
    (Acts s p → s.now + 1 ≤ u → rs ≠ [] → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      ¬ (rs.map (·.witness)).Nodup → step s (.mint p u rs) = .error .duplicateWitness) ∧
    (Acts s p → s.now + 1 ≤ u → rs ≠ [] → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = none →
      step s (.mint p u rs) = .error .notCheckpointState) ∧
    (∀ ks, Acts s p → s.now + 1 ≤ u → rs ≠ [] → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = some ks →
      (∃ x ∈ rs, x.witness ∉ ks.witnesses) → step s (.mint p u rs) = .error .unlistedWitness) ∧
    (∀ ks r rest, rs = r :: rest → Acts s p → s.now + 1 ≤ u → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = some ks →
      (∀ x ∈ rs, x.witness ∈ ks.witnesses) → (∃ x ∈ rs, x.facts ≠ r.facts) →
      step s (.mint p u rs) = .error .disagreeingReplies) ∧
    (∀ ks r rest, rs = r :: rest → Acts s p → s.now + 1 ≤ u → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = some ks →
      (∀ x ∈ rs, x.witness ∈ ks.witnesses) → (∀ x ∈ rs, x.facts = r.facts) →
      ¬ (r.facts.ee = s.checkpoint ∧ r.facts.k = ks.key ∧ r.facts.n = ks.next ∧
        r.facts.b = ks.witnesses ∧ r.facts.bt = ks.threshold) →
      step s (.mint p u rs) = .error .notCheckpointState) ∧
    (∀ ks r rest, rs = r :: rest → Acts s p → s.now + 1 ≤ u → (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) →
      (rs.map (·.witness)).Nodup → s.checkpointState = some ks →
      (∀ x ∈ rs, x.witness ∈ ks.witnesses) → (∀ x ∈ rs, x.facts = r.facts) →
      r.facts.ee = s.checkpoint → r.facts.k = ks.key → r.facts.n = ks.next →
      r.facts.b = ks.witnesses → r.facts.bt = ks.threshold → (∃ x ∈ rs, u < x.dt) →
      step s (.mint p u rs) = .error .futureDated) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 => ?_,
    fun h1 h2 h3 h4 h5 => ?_, fun h1 h2 h3 h4 h5 h6 => ?_, fun ks h1 h2 h3 h4 h5 h6 h7 => ?_,
    fun ks r rest h0 h1 h2 h3 h4 h5 h6 h7 => ?_, fun ks r rest h0 h1 h2 h3 h4 h5 h6 h7 h8 => ?_,
    fun ks r rest h0 h1 h2 h3 h4 h5 h6 h7 h8 h9 h10 h11 h12 h13 => ?_⟩
  · simp [step, acts_refused h, bind, Except.bind]
  · have : ¬ s.now + 1 ≤ u := Nat.not_le.mpr h2
    simp [step, acts_ok h1, this, bind, Except.bind]
  · subst h3; simp [step, acts_ok h1, h2, bind, Except.bind, pure, Except.pure]; rfl
  · obtain ⟨r, rest, rfl⟩ := List.exists_cons_of_ne_nil h3
    obtain ⟨x, hx, hn⟩ := h4
    have hb : ((r :: rest).all fun x => s.replies.contains ⟨p, x⟩) = false :=
      Bool.eq_false_iff.mpr (fun hc => hn (by simpa using List.all_eq_true.mp hc x hx))
    have h2' : s.next.now ≤ u := h2
    simp only [step, acts_ok (s := s.next) h1, h2', State.next_replies, hb, bind, Except.bind, pure,
      Except.pure, Bool.false_eq_true, ↓reduceIte]
  · obtain ⟨r, rest, rfl⟩ := List.exists_cons_of_ne_nil h3
    simp_all [step, acts_ok h1, bind, Except.bind, pure, Except.pure, List.all_eq_true] <;> rfl
  · obtain ⟨r, rest, rfl⟩ := List.exists_cons_of_ne_nil h3
    simp_all [step, acts_ok h1, bind, Except.bind, pure, Except.pure, List.all_eq_true] <;> rfl
  · obtain ⟨r, rest, rfl⟩ := List.exists_cons_of_ne_nil h3
    obtain ⟨x, hx, hn⟩ := h7
    have ha : ((r :: rest).all fun x => s.replies.contains ⟨p, x⟩) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h4 x hx)
    have hb : ((r :: rest).all fun x => ks.witnesses.contains x.witness) = false :=
      Bool.eq_false_iff.mpr (fun hc => hn (by simpa using List.all_eq_true.mp hc x hx))
    have h2' : s.next.now ≤ u := h2
    have h6' : s.next.checkpointState = some ks := h6
    simp only [step, acts_ok (s := s.next) h1, h2', State.next_replies, ha, h5, h6', hb, bind,
      Except.bind, pure, Except.pure, Bool.false_eq_true, ↓reduceIte]
  · subst h0
    obtain ⟨x, hx, hn⟩ := h7
    have ha : ((r :: rest).all fun x => s.replies.contains ⟨p, x⟩) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h3 x hx)
    have hw : ((r :: rest).all fun x => ks.witnesses.contains x.witness) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h6 x hx)
    have hb : ((r :: rest).all fun x => x.facts == r.facts) = false :=
      Bool.eq_false_iff.mpr (fun hc => hn (by simpa using List.all_eq_true.mp hc x hx))
    have h2' : s.next.now ≤ u := h2
    have h5' : s.next.checkpointState = some ks := h5
    simp only [step, acts_ok (s := s.next) h1, h2', State.next_replies, ha, h4, h5', hw, hb, bind,
      Except.bind, pure, Except.pure, Bool.false_eq_true, ↓reduceIte]
  · subst h0
    simp_all [step, acts_ok h1, bind, Except.bind, pure, Except.pure, List.all_eq_true] <;>
      first | rfl | skip
  · subst h0
    obtain ⟨x, hx, hn⟩ := h13
    have ha : ((r :: rest).all fun x => s.replies.contains ⟨p, x⟩) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h3 x hx)
    have hw : ((r :: rest).all fun x => ks.witnesses.contains x.witness) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h6 x hx)
    have hf : ((r :: rest).all fun x => x.facts == r.facts) = true :=
      List.all_eq_true.mpr (fun x hx => by simpa using h7 x hx)
    have hc : (r.facts.ee == s.next.checkpoint && r.facts.k == ks.key && r.facts.n == ks.next &&
        r.facts.b == ks.witnesses && r.facts.bt == ks.threshold) = true := by
      simp [h8, h9, h10, h11, h12]
    have hb : ((r :: rest).all fun x => decide (x.dt ≤ u)) = false :=
      Bool.eq_false_iff.mpr (fun hc => Nat.lt_irrefl _
        (Nat.lt_of_lt_of_le hn (by simpa using List.all_eq_true.mp hc x hx)))
    have h2' : s.next.now ≤ u := h2
    have h5' : s.next.checkpointState = some ks := h5
    simp only [step, acts_ok (s := s.next) h1, h2', State.next_replies, ha, h4, h5', hw, hf, hc, hb,
      bind, Except.bind, pure, Except.pure, Bool.false_eq_true, ↓reduceIte]

theorem burn_ok_iff {s s' : State} {p : Party} {a : Attestation} :
    step s (.burn p a) = .ok s' ↔
      Acts s p ∧ (⟨a, p⟩ : Token) ∈ s.tokens ∧
      s' = { s with now := s.now + 1, tokens := s.tokens.erase ⟨a, p⟩ } := by
  by_cases ht : (⟨a, p⟩ : Token) ∈ s.tokens <;> cases p <;> cases hw : s.willing <;>
    simp [step, State.next, acts, Acts, hw, ht, pure, Except.pure, bind, Except.bind] <;>
    (try constructor) <;> (try intro h) <;> (try (subst h; rfl)) <;> (try (cases h; rfl)) <;> simp_all

theorem burn_refusals {s : State} {p : Party} {a : Attestation} :
    (¬ Acts s p → step s (.burn p a) = .error .unwillingController) ∧
    (Acts s p → (⟨a, p⟩ : Token) ∉ s.tokens → step s (.burn p a) = .error .noToken) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_⟩ <;> cases p <;>
    simp_all [Acts, step, State.next, acts, pure, Except.pure, bind, Except.bind]

theorem spend_ok_iff {s s' : State} {c : Consumer} {p : Party} {k : Key} {u : Time}
    {a : Option Attestation} :
    step s (.spend c p k u a) = .ok s' ↔
      s.suspended = false ∧ s.claim = none ∧ s.now + 1 ≤ u ∧ canSign s p k = true ∧
      (∃ ks, s.checkpointState = some ks ∧ ks.key = k) ∧
      fresh s c u a (fun _ => true) = .ok () ∧
      s' = { s with now := s.now + 1, accepted := s.accepted ++ [⟨c, .keys p k, s.now + 1, u, s.checkpoint, a⟩] } := by
  constructor
  · intro h
    simp only [step, acts, bind, Except.bind, pure, Except.pure] at h
    repeat' (split at h)
    all_goals (first | (simp at h; done) | (injection h with h; subst h; simp_all) | skip)
  · intro h
    simp only [step, acts, bind, Except.bind, pure, Except.pure]
    repeat' split
    all_goals (first | (simp_all; done) | skip)

theorem spend_refusals {s : State} {c : Consumer} {p : Party} {k : Key} {u : Time}
    {a : Option Attestation} :
    (s.suspended = true → step s (.spend c p k u a) = .error .suspendedCheckpoint) ∧
    (s.suspended = false → s.claim.isSome = true →
      step s (.spend c p k u a) = .error .keysRetired) ∧
    (s.suspended = false → s.claim = none → u < s.now + 1 →
      step s (.spend c p k u a) = .error .expiredValidity) ∧
    (s.suspended = false → s.claim = none → s.now + 1 ≤ u → canSign s p k = false →
      step s (.spend c p k u a) = .error .cannotSign) ∧
    (s.suspended = false → s.claim = none → s.now + 1 ≤ u → canSign s p k = true →
      (∀ ks, s.checkpointState = some ks → ks.key ≠ k) →
      step s (.spend c p k u a) = .error .notCheckpointKey) ∧
    (∀ r, s.suspended = false → s.claim = none → s.now + 1 ≤ u → canSign s p k = true →
      (∃ ks, s.checkpointState = some ks ∧ ks.key = k) →
      fresh s c u a (fun _ => true) = .error r → step s (.spend c p k u a) = .error r) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 => ?_,
    fun h1 h2 h3 h4 h5 => ?_, fun r h1 h2 h3 h4 h5 h6 => ?_⟩
  · simp [step, h, bind, Except.bind]
  · simp [step, h1, h2, bind, Except.bind]; rfl
  · have : ¬ s.now + 1 ≤ u := Nat.not_le.mpr h3
    simp [step, h1, h2, this, bind, Except.bind]; rfl
  · simp [step, h1, h2, h3, h4, bind, Except.bind]; rfl
  · cases hk : s.checkpointState with
    | none => simp [step, h1, h2, h3, h4, hk, bind, Except.bind]; rfl
    | some ks => have := h5 ks hk; simp [step, h1, h2, h3, h4, hk, this, bind, Except.bind]; rfl
  · obtain ⟨ks, hk, hkey⟩ := h5
    simp [step, h1, h2, h3, h4, hk, hkey, h6, bind, Except.bind, pure, Except.pure]

theorem consume_ok_iff {s s' : State} {c : Consumer} {p : Party} {view : Seq} {q : Query}
    {u : Time} {a : Option Attestation} :
    step s (.consume c p view q u a) = .ok s' ↔
      Acts s p ∧ s.suspended = false ∧ s.now + 1 ≤ u ∧ view < s.kel.length ∧
      s.checkpoint ≤ view ∧ laterEstablishment s.kel s.checkpoint view = false ∧
      obtains s p (view + 1) = true ∧ q.holds (s.kel.take (view + 1)) = true ∧
      fresh s c u a (fun att => match c.comparison with
        | .establishment => true
        | .latestEvent => att.namesLatest s.kel view) = .ok () ∧
      s' = { s with now := s.now + 1, accepted := s.accepted ++ [⟨c, .anchor p view q, s.now + 1, u, s.checkpoint, a⟩] } := by
  constructor
  · intro h
    simp only [step, acts, bind, Except.bind, pure, Except.pure] at h
    repeat' (split at h)
    all_goals (first | (simp at h; done) | (injection h with h; subst h; cases p <;> simp_all [Acts] <;> assumption) | skip)
  · rintro ⟨hA, h1, h2, h3, h4, h5, h6, h7, hf, rfl⟩
    have hf' : (fresh s.next c u a fun att => match c.comparison with
      | .establishment => true | .latestEvent => att.namesLatest s.next.kel view) = .ok () := hf
    have h4' : ¬ s.next.kel.length ≤ view := Nat.not_le.mpr h3
    simp [step, acts_ok (s := s.next) hA, hf', h1, h2, h3, h4, h5, h6, h7, h4', bind, Except.bind, pure, Except.pure]
    split <;> rename_i heq <;> first | rfl | cases (hf.symm.trans heq)

theorem consume_refusals {s : State} {c : Consumer} {p : Party} {view : Seq} {q : Query}
    {u : Time} {a : Option Attestation} :
    (¬ Acts s p → step s (.consume c p view q u a) = .error .unwillingController) ∧
    (Acts s p → s.suspended = true → step s (.consume c p view q u a) = .error .suspendedCheckpoint) ∧
    (Acts s p → s.suspended = false → u < s.now + 1 →
      step s (.consume c p view q u a) = .error .expiredValidity) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → s.kel.length ≤ view →
      step s (.consume c p view q u a) = .error .beyondLog) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length → view < s.checkpoint →
      step s (.consume c p view q u a) = .error .beforeCheckpoint) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length → s.checkpoint ≤ view →
      laterEstablishment s.kel s.checkpoint view = true →
      step s (.consume c p view q u a) = .error .signedByLaterKeys) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length → s.checkpoint ≤ view →
      laterEstablishment s.kel s.checkpoint view = false → obtains s p (view + 1) = false →
      step s (.consume c p view q u a) = .error .withheld) ∧
    (Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length → s.checkpoint ≤ view →
      laterEstablishment s.kel s.checkpoint view = false → obtains s p (view + 1) = true →
      q.holds (s.kel.take (view + 1)) = false →
      step s (.consume c p view q u a) = .error .notAnchored) ∧
    (∀ r, Acts s p → s.suspended = false → s.now + 1 ≤ u → view < s.kel.length →
      s.checkpoint ≤ view → laterEstablishment s.kel s.checkpoint view = false →
      obtains s p (view + 1) = true → q.holds (s.kel.take (view + 1)) = true →
      fresh s c u a (fun att => match c.comparison with
        | .establishment => true
        | .latestEvent => att.namesLatest s.kel view) = .error r →
      step s (.consume c p view q u a) = .error r) := by
  refine ⟨fun h => ?_, fun h1 h2 => ?_, fun h1 h2 h3 => ?_, fun h1 h2 h3 h4 => ?_,
    fun h1 h2 h3 h4 h5 => ?_, fun h1 h2 h3 h4 h5 h6 => ?_, fun h1 h2 h3 h4 h5 h6 h7 => ?_,
    fun h1 h2 h3 h4 h5 h6 h7 h8 => ?_, fun r h1 h2 h3 h4 h5 h6 h7 h8 h9 => ?_⟩
  · simp [step, acts_refused h, bind, Except.bind]
  · simp [step, acts_ok h1, h2, bind, Except.bind]
  · have : ¬ s.now + 1 ≤ u := Nat.not_le.mpr h3
    simp [step, acts_ok h1, h2, this, bind, Except.bind]; rfl
  · have : ¬ view < s.kel.length := Nat.not_lt.mpr h4
    simp [step, acts_ok h1, h2, h3, this, bind, Except.bind]; rfl
  · have : ¬ s.checkpoint ≤ view := Nat.not_le.mpr h5
    simp [step, acts_ok h1, h2, h3, h4, this, bind, Except.bind]; rfl
  · simp [step, acts_ok h1, h2, h3, h4, h5, h6, bind, Except.bind]; rfl
  · simp [step, acts_ok h1, h2, h3, h4, h5, h6, h7, bind, Except.bind]; rfl
  · simp [step, acts_ok h1, h2, h3, h4, h5, h6, h7, h8, bind, Except.bind]; rfl
  · cases hcmp : c.comparison <;> simp_all [step, acts_ok h1, bind, Except.bind, pure, Except.pure]

end CardanoKeri.Freshness
