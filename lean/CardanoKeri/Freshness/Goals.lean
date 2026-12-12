import CardanoKeri.Freshness.Machine
import CardanoKeri.Freshness.Scenarios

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
witness receipted by the reply's date, that date is not in the future, and
the witness receipted no later event by that date: an honest witness can be
behind the log, never ahead of what it receipted, never wrong about it. -/
theorem held_reply_honest_or_forged {s : State} (reach : Reach s) {h : Held}
    (mem : h ∈ s.replies) :
    (∃ n, 0 < n ∧ factsOf (s.kel.take n) = some h.reply.facts ∧
      (∃ e, s.kel[n - 1]? = some e ∧ h.reply.witness ∈ e.receipts ∧ e.madeAt ≤ h.reply.dt) ∧
      (∀ i e, s.kel[i]? = some e → h.reply.witness ∈ e.receipts → e.madeAt ≤ h.reply.dt →
        i < n) ∧
      h.reply.dt ≤ s.now) ∨
      h.reply.witness ∈ s.compromised := by
  sorry

/-- **A minted attestation is backed by distinct listed witnesses** (R3).
Given a reachable state and a token, then its holder holds `count` replies, at
least one, from distinct witnesses of the key state the attestation names,
each agreeing with the attested facts and dated no earlier than the attested
time, and one of them dated exactly at it; the attested key and next key are
those of that key state. -/
theorem minted_attestation_witnessed {s : State} (reach : Reach s) {t : Token}
    (mem : t ∈ s.tokens) :
    ∃ ks, stateAt s.kel t.attestation.ee = some ks ∧ ks.key = t.attestation.k ∧
      ks.next = t.attestation.n ∧
    ∃ rs : List Reply, rs.length = t.attestation.count ∧ 0 < rs.length ∧
      (rs.map (·.witness)).Nodup ∧
      (∀ r ∈ rs, (⟨t.holder, r⟩ : Held) ∈ s.replies ∧ r.witness ∈ ks.witnesses ∧
        r.facts.s = t.attestation.s ∧ r.facts.d = t.attestation.d ∧
        r.facts.ee = t.attestation.ee ∧ r.facts.k = t.attestation.k ∧
        r.facts.n = t.attestation.n ∧ t.attestation.attestedAt ≤ r.dt) ∧
      ∃ r ∈ rs, r.dt = t.attestation.attestedAt := by
  sorry

/-- **No reply is dated after the mint's upper bound** (R3).
Given a mint accepted in a transaction with upper validity bound `u`, then the
chain's time is within it, every reply is dated at most `u`, the new token is
the only change, it is held by the minter, it counts the replies and its
attested time is the oldest reply date. -/
theorem mint_dates_bounded {s s' : State} {p : Party} {u : Time} {rs : List Reply}
    (h : step s (.mint p u rs) = .ok s') :
    s.now ≤ u ∧ ∃ t, s' = { s with tokens := s.tokens ++ [t] } ∧ t.holder = p ∧
      t.attestation.count = rs.length ∧
      (∀ r ∈ rs, r.dt ≤ u ∧ t.attestation.attestedAt ≤ r.dt) ∧
      ∃ r ∈ rs, r.dt = t.attestation.attestedAt := by
  sorry

/-! ## 2. Consuming as keys -/

/-- **A consumer that requires freshness accepts only a key current within its
maximum age** (R1, R2, R5.1, R10; stories `leaked-old-key-stale-checkpoint`,
`four-lagging-witnesses`).
Given a reachable state and a recorded spend accepted by a consumer requiring
at least `minCount` witnesses at most `maxAge` old, when the witnesses listed
by the checkpoint's key state at that spend that did not receipt the next
establishment event, plus those whose keys the attacker holds, are fewer than
`minCount`, then the signing key was the log's current key at some time `τ`
no later than the spend and no more than `maxAge` before its upper bound. -/
theorem fresh_spend_signer_was_current {s : State} (reach : Reach s)
    {acc : Acceptance} (mem : acc ∈ s.accepted) {r : Requirement}
    (requires : acc.consumer.requirement = some r) {p : Party} {signer : Key}
    (keys : acc.use = .keys p signer)
    (bound : keysBehind s acc.checkpoint + compromisedListed s acc.checkpoint < r.minCount) :
    ∃ τ, acc.upper ≤ τ + r.maxAge ∧ τ ≤ acc.time ∧ keyAt s.kel τ = some signer := by
  sorry

/-- **When the rotation keeps the roster, at most `N - bt` witnesses lag**
(R10). Given a reachable state, when the next establishment event after `cp`
keeps the witness list of `cp`, then the listed witnesses that did not receipt
it are at most the number of distinct listed witnesses less its threshold. -/
theorem kept_roster_lag_bounded {s : State} (reach : Reach s) {cp i : Seq} {ks ks' : KeyState}
    (at_cp : stateAt s.kel cp = some ks) (next : nextEstablishment s.kel cp = some i)
    (at_i : stateAt s.kel i = some ks') (kept : ks'.witnesses = ks.witnesses) :
    keysBehind s cp ≤ (listedAt s cp).length - ks'.threshold := by
  sorry

/-- **When the rotation is jointly confirmed, at most `N - M` witnesses lag**
(principle XIV, R10, R11). Given a reachable state, when the next establishment
event after `cp` carries the outgoing quorum `M` of the distinct witnesses
listed at `cp`, then at most `N - M` of them did not receipt it. -/
theorem joint_rotation_lag_bounded {s : State} (reach : Reach s) {cp i : Seq}
    (est : (stateAt s.kel cp).isSome) (next : nextEstablishment s.kel cp = some i)
    (joint : jointAt s.kel s.faultBound i = true) :
    keysBehind s cp ≤
      (listedAt s cp).length - outgoingQuorum s.faultBound (listedAt s cp).length := by
  sorry

/-- **Lagging witnesses satisfy a minimum that does not exceed them** (R10;
story `four-lagging-witnesses`). There is a reachable state where a rotation
that kept a roster of twelve with threshold eight left four witnesses behind,
no witness key is compromised, a consumer requiring four witnesses accepted
the attacker's spend with a key that was not current, and a consumer
requiring five refuses the same spend with the same attestation. -/
theorem lagging_witnesses_satisfy_a_low_minimum :
    ∃ s, Reach s ∧ ∃ acc ∈ s.accepted, ∃ k a, acc.use = .keys .attacker k ∧
      acc.consumer = fourWitnesses ∧ acc.attestation = some a ∧
      keyAt s.kel acc.time ≠ some k ∧ compromisedListed s acc.checkpoint = 0 ∧
      keysBehind s acc.checkpoint = 4 ∧
      step s (.spend fiveWitnesses .attacker k acc.upper (some a)) = .error .tooFewWitnesses := by
  sorry

/-- **A rotation that replaces the roster leaves every listed witness behind**
(R10; story `rotation-replaces-the-roster`). There is a reachable state where
a consumer requiring every witness the checkpoint lists accepted the
attacker's spend with a key that was not current, with no witness key
compromised: all the listed witnesses were cut by the rotation. -/
theorem replaced_roster_satisfies_any_minimum :
    ∃ s, Reach s ∧ ∃ acc ∈ s.accepted, ∃ r k, acc.use = .keys .attacker k ∧
      acc.consumer.requirement = some r ∧ r.minCount = (listedAt s acc.checkpoint).length ∧
      keyAt s.kel acc.time ≠ some k ∧ compromisedListed s acc.checkpoint = 0 ∧
      keysBehind s acc.checkpoint = (listedAt s acc.checkpoint).length := by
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
    s'.tokens = s.tokens ∧ s'.kel = s.kel ∧ s'.checkpoint = s.checkpoint ∧ s'.now = s.now := by
  sorry

/-- **Anchor consumption consumes nothing either** (R3). -/
theorem consume_keeps_tokens {s s' : State} {c : Consumer} {p : Party} {view : Seq}
    {q : Query} {u : Time} {a : Option Attestation}
    (h : step s (.consume c p view q u a) = .ok s') :
    s'.tokens = s.tokens ∧ s'.kel = s.kel ∧ s'.checkpoint = s.checkpoint ∧ s'.now = s.now := by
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
      s' = { s with checkpoint := to, claim := none, stakeHeld := 0, slashed := s.slashed ++ slashOf p s.claim } := by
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
acceptance that did not receipt the event after `view`, plus those whose keys
the attacker holds, are fewer than `minCount`, then the presented events are
the whole log as it stood at some `τ` no later than the acceptance and no more
than `maxAge` before its upper bound. -/
theorem fresh_anchor_reads_the_log_within_age {s : State} (reach : Reach s)
    {acc : Acceptance} (mem : acc ∈ s.accepted) {r : Requirement}
    (requires : acc.consumer.requirement = some r)
    (latest : acc.consumer.comparison = .latestEvent) {p : Party} {view : Seq} {q : Query}
    (use : acc.use = .anchor p view q)
    (bound : behind s acc.checkpoint (view + 1) + compromisedListed s acc.checkpoint <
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
    (bound : behind s acc.checkpoint (view + 1) + compromisedListed s acc.checkpoint <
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
      behind s acc.checkpoint (view + 1) + compromisedListed s acc.checkpoint < r.minCount ∧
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
      .ok { s with checkpoint := to, claim := none, stakeHeld := 0, slashed := s.slashed ++ slashOf .hunter s.claim } := by
  sorry

/-- **With public witnesses a hunter obtains honest replies** (R7, R10).
Given a reachable state whose witnesses are public, when `w` has receipted
some event, then the hunter's query is accepted and adds `w`'s reply, dated
now and reporting the log up to what `w` has. -/
theorem public_witnesses_answer_a_hunter {s : State} (reach : Reach s)
    (pub : s.witnessesPublic = true) {w : Witness} (has : 0 < seenBy s.seen w) :
    ∃ f, factsOf (s.kel.take (seenBy s.seen w)) = some f ∧
      step s (.query .hunter w) = .ok { s with replies := s.replies ++ [⟨.hunter, ⟨w, s.now, f⟩⟩] } := by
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
credential whose revocation the log made at least `D` before. -/
theorem private_witnesses_drag_without_bound (D : Time) :
    ∃ s, Reach s ∧ s.willing = false ∧ s.witnessesPublic = false ∧
      ∃ acc ∈ s.accepted, acc.consumer.requirement = none ∧
      ∃ p view cr, acc.use = .anchor p view (.valid cr) ∧
      ∃ e ∈ s.kel, Seal.revoke cr ∈ e.seals ∧ e.madeAt + D ≤ acc.time := by
  sorry

/-- **A willing controller attests with private witnesses** (R4; story
`one-attestation-two-maximum-ages`).
Given a reachable state of a willing controller whose checkpoint holds the
log's latest establishment event, then, without any change of publicity or
checkpoint, it can reach a state holding a token that names the checkpoint,
counts every distinct witness of the current key state that has the whole
log, and is dated now. -/
theorem willing_controller_attests_privately {s : State} (reach : Reach s)
    (willing : s.willing = true)
    (current : (latestEstablishment s.kel).map (·.1) = some s.checkpoint)
    (nonempty : upToDate s ≠ []) :
    ∃ s', Steps s s' ∧ s'.witnessesPublic = s.witnessesPublic ∧
      s'.checkpoint = s.checkpoint ∧
      ∃ t ∈ s'.tokens, t.holder = .controller ∧ t.attestation.ee = s.checkpoint ∧
        t.attestation.count = (upToDate s).length ∧ t.attestation.attestedAt = s.now := by
  sorry

/-- **The witnesses that receipted the latest event have the whole log**
(R4, R10). Given a reachable state, at least the threshold of the current
roster has the whole log. -/
theorem current_roster_has_enough_up_to_date {s : State} (reach : Reach s) {i : Seq}
    {ks : KeyState} (latest : latestEstablishment s.kel = some (i, ks)) :
    ks.threshold ≤ (upToDate s).length := by
  sorry

/-! ## 5b. The suspension (R11 to R15) -/

/-- **While suspended, no consumer accepts a signature under the checkpoint's
keys, whatever attestation exists** (R11; story
`rotation-replaces-the-roster-suspended`). Given a state whose checkpoint is
suspended, then every spend is refused. -/
theorem no_spend_while_suspended {s : State} (suspended : s.suspended = true) (c : Consumer)
    (p : Party) (k : Key) (u : Time) (a : Option Attestation) :
    Refused s (.spend c p k u a) := by
  sorry

/-- **Nor any anchored content** (R11). Same Given; every anchor consumption is
refused. -/
theorem no_anchor_while_suspended {s : State} (suspended : s.suspended = true) (c : Consumer)
    (p : Party) (view : Seq) (q : Query) (u : Time) (a : Option Attestation) :
    Refused s (.consume c p view q u a) := by
  sorry

/-- **A suspended checkpoint moves only by lifting** (R15). Same Given; every
advance is refused. -/
theorem no_advance_while_suspended {s : State} (suspended : s.suspended = true) (p : Party)
    (to : Seq) : Refused s (.advance p to) := by
  sorry

/-- **A suspension on a rotation that lacks the quorum is final** (R11, R15;
story `rotation-replaces-the-roster-suspended`). Given a reachable suspended
state whose settled rotation lacks the outgoing quorum, then in every state
reached from it the checkpoint is still suspended and every spend is refused. -/
theorem unfollowable_suspension_stays {s s' : State} (reach : Reach s)
    (suspended : s.suspended = true) {i : Seq} (settled : s.settled = some i)
    (unjoint : jointAt s.kel s.faultBound i = false) (later : Steps s s') :
    s'.suspended = true ∧
      ∀ c p k u a, Refused s' (.spend c p k u a) := by
  sorry

/-- **The suspender's stake is held in the checkpoint while its claim is open**
(R18). Given a reachable state, then the checkpoint holds exactly the open
claim's stake, and nothing when no claim is open. -/
theorem stake_held_while_claimed {s : State} (reach : Reach s) :
    s.stakeHeld = ((s.claim.map (·.bond)).getD 0) := by
  sorry

/-- **An unrefuted claim pays the freeze bond to its suspender** (R16, R17;
story `healthy-checkpoint-suspended-without-a-refuter`). Given an accepted
settlement, then the claim's suspender is paid the freeze bond `B` and its
own stake back (R18), the checkpoint holds neither `B` nor the stake and is suspended at the claimed rotation, and nothing
else changes: no consumer acceptance, token, slash or earlier payout moves. -/
theorem settlement_pays_the_freeze_bond {s s' : State} {p : Party}
    (h : step s (.settle p) = .ok s') :
    ∃ c, s.claim = some c ∧
      s' = { s with claim := none, stakeHeld := 0, suspended := true, settled := some c.rotation,
                    bondHeld := false, payouts := s.payouts ++ [(c.suspender, s.freezeBond + c.bond)] } := by
  sorry

/-- **Rollback is always possible while the receipts exist, and costs the
freeze bond again** (R15, R17; story `healthy-checkpoint-lifted-after-settlement`). Given a
reachable suspended state whose settled rotation carries the outgoing quorum,
when a party able to act and to obtain the rotation lifts it, then the
checkpoint follows the rotation and is no longer suspended, the party re-posts
the freeze bond `B`, and every earlier payout, slash and token stays as it was. -/
theorem lifting_follows_the_rotation {s : State} (reach : Reach s)
    (suspended : s.suspended = true) {i : Seq} (settled : s.settled = some i)
    (joint : jointAt s.kel s.faultBound i = true) {p : Party}
    (acting : p = .controller → s.willing = true) (obtain : obtains s p (i + 1) = true) :
    step s (.lift p) =
      .ok { s with checkpoint := i, suspended := false, settled := none, bondHeld := true,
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

/-- **The bet decides only the ending** (R13). Given a reachable state with an
open claim, then in every state reached from it the claim is still open, or
the checkpoint is suspended, or it stands at or past the claimed rotation. -/
theorem claim_ends_past_the_rotation_or_suspended {s s' : State} (reach : Reach s) {c : Claim}
    (open_ : s.claim = some c) (later : Steps s s') :
    s'.claim = some c ∨ s'.suspended = true ∨ c.rotation ≤ s'.checkpoint := by
  sorry

/-- **Only the committed rotation backs a claim** (R11, R12). Given an accepted
claim, then it names the first establishment event after the checkpoint, whose
key is the one the checkpoint committed as next, the claimant could obtain it,
and the claim locks the registry's bond from the claimant at this instant. -/
theorem claim_needs_the_committed_rotation {s s' : State} {p : Party} {i : Seq}
    (h : step s (.suspend p i) = .ok s') :
    nextEstablishment s.kel s.checkpoint = some i ∧
      (∃ ks ks', s.checkpointState = some ks ∧ stateAt s.kel i = some ks' ∧ ks'.key = ks.next) ∧
      obtains s p (i + 1) = true ∧ s' = { s with claim := some ⟨p, i, s.now, s.bond⟩, stakeHeld := s.bond } := by
  sorry

/-- **A checkpoint is suspended only by a claim that matured unrefuted** (R12).
Given a step that suspends the checkpoint, then it is a settlement of an open
claim whose window had elapsed. -/
theorem suspension_only_by_settlement {s s' : State} {a : Action}
    (h : step s a = .ok s') (before : s.suspended = false) (after : s'.suspended = true) :
    ∃ p c, a = .settle p ∧ s.claim = some c ∧ c.openedAt + s.window ≤ s.now := by
  sorry

/-- **A KEL that cannot proceed is always suspendable** (R12, completeness).
Given a reachable, unsuspended state with no open claim, when the first
establishment event after the checkpoint lacks the outgoing quorum of the
checkpoint's roster and some party able to act can obtain it, then a state in
which the checkpoint is suspended is reachable from it. -/
theorem unfollowable_rotation_is_suspendable {s : State} (reach : Reach s)
    (alive : s.suspended = false) (none_open : s.claim = none) {i : Seq}
    (next : nextEstablishment s.kel s.checkpoint = some i)
    (unjoint : jointAt s.kel s.faultBound i = false) {p : Party}
    (acting : p = .controller → s.willing = true) (obtain : obtains s p (i + 1) = true) :
    ∃ s', Steps s s' ∧ s'.suspended = true := by
  sorry

/-- **A claim on a rotation that lacks the quorum cannot be refuted** (R12).
Given a reachable state with an open claim on a rotation that lacks the
outgoing quorum, then every accepted step keeps the claim open or settles it
into a suspension. -/
theorem unfollowable_claim_stands {s s' : State} (reach : Reach s) {c : Claim}
    (open_ : s.claim = some c) (unjoint : jointAt s.kel s.faultBound c.rotation = false)
    {a : Action} (h : step s a = .ok s') :
    s'.claim = some c ∨ (s'.claim = none ∧ s'.suspended = true) := by
  sorry

/-- **A live refuter saves a checkpoint whose rotation is jointly confirmed**
(R12, soundness under a live refuter; story `healthy-checkpoint-claim-refuted`).
Given a reachable state with an open claim on a rotation that carries the
outgoing quorum, when a party able to act and to obtain the rotation refutes
within the window, then the refutation is accepted, the checkpoint advances to
the rotation, the claim is gone, the checkpoint is not suspended, and the
claimant's bond is paid to the refuter (R12, R13). -/
theorem live_refuter_saves_a_followable_checkpoint {s : State} (reach : Reach s) {c : Claim}
    (open_ : s.claim = some c) (joint : jointAt s.kel s.faultBound c.rotation = true)
    (inWindow : s.now < c.openedAt + s.window) {p : Party}
    (acting : p = .controller → s.willing = true) (obtain : obtains s p (c.rotation + 1) = true) :
    step s (.refute p) =
      .ok { s with checkpoint := c.rotation, claim := none, stakeHeld := 0,
                   slashed := s.slashed ++ [⟨c.suspender, p, c.bond⟩] } ∧
      s.suspended = false := by
  sorry

/-- **A refuted suspender always loses the bond to the refuter** (R12).
Given an open claim, when an accepted step closes it without a suspension,
then that step was a refutation or an advance, and exactly the claim's bond is
recorded as slashed from its suspender and paid to the acting party. -/
theorem refuted_suspender_loses_the_bond {s s' : State} {c : Claim} (open_ : s.claim = some c)
    {a : Action} (h : step s a = .ok s') (closed : s'.claim = none)
    (alive : s'.suspended = false) :
    ∃ p, (a = .refute p ∨ ∃ to, a = .advance p to) ∧
      s'.slashed = s.slashed ++ [⟨c.suspender, p, c.bond⟩] := by
  sorry

/-- **A willing controller can always refute a false claim** (R14). Given a
reachable state of a willing controller with an open claim on a jointly
confirmed rotation, within the window, then the controller's refutation is
accepted whatever the witnesses' publicity and pays it the claimant's bond. -/
theorem willing_controller_refutes {s : State} (reach : Reach s) (willing : s.willing = true)
    {c : Claim} (open_ : s.claim = some c) (joint : jointAt s.kel s.faultBound c.rotation = true)
    (inWindow : s.now < c.openedAt + s.window) :
    ∃ s', step s (.refute .controller) = .ok s' ∧ s'.suspended = false ∧
      s'.slashed = s.slashed ++ [⟨c.suspender, .controller, c.bond⟩] := by
  sorry

/-- **Taking down the only endpoint does not silence the controller** (R14;
stories `endpoint-down-no-hunter-refutes`, `endpoint-down-controller-refutes`).
There is a reachable state with the attacker's claim open on a jointly
confirmed rotation and the witnesses private, where the hunter's refutation
is refused as withheld and the controller's is accepted, paying it the bond. -/
theorem controller_refutes_when_the_endpoint_is_down :
    ∃ s, Reach s ∧ s.witnessesPublic = false ∧ ∃ c, s.claim = some c ∧
      c.suspender = .attacker ∧ jointAt s.kel s.faultBound c.rotation = true ∧
      step s (.refute .hunter) = .error .withheld ∧
      ∃ s', step s (.refute .controller) = .ok s' ∧
        s'.slashed = s.slashed ++ [⟨.attacker, .controller, c.bond⟩] := by
  sorry

/-- **A rotation the registry cannot follow ends in suspension** (R11, R12;
stories `rotation-replaces-the-roster-claimed`, `-suspended`). There are
reachable states `s` and a later `s'` where in `s` the attacker's spend with a
retired key was accepted and the advance to the rotation is refused for want
of joint confirmation, and in `s'` the claim has settled, so the same spend is
refused whatever attestation is presented. -/
theorem unfollowable_rotation_ends_in_suspension :
    ∃ s s', Reach s ∧ Steps s s' ∧ ∃ acc ∈ s.accepted, ∃ k i, acc.use = .keys .attacker k ∧
      keyAt s.kel acc.time ≠ some k ∧ nextEstablishment s.kel s.checkpoint = some i ∧
      step s (.advance .hunter i) = .error .notJointlyConfirmed ∧
      s'.suspended = true ∧ ∀ a, Refused s' (.spend acc.consumer .attacker k acc.upper a) := by
  sorry

/-- **A competitor's claim against a healthy checkpoint is refuted and pays
the refuter** (R12; story `healthy-checkpoint-claim-refuted`). There is a
reachable state where the attacker's claim is open on a jointly confirmed
rotation and the hunter's refutation is accepted, slashing the attacker's
bond to the hunter, and the checkpoint stays unsuspended. -/
theorem healthy_claim_refuted_and_slashed :
    ∃ s, Reach s ∧ ∃ c, s.claim = some c ∧ c.suspender = .attacker ∧
      jointAt s.kel s.faultBound c.rotation = true ∧
      ∃ s', step s (.refute .hunter) = .ok s' ∧ s'.suspended = false ∧
        s'.slashed = s.slashed ++ [⟨.attacker, .hunter, c.bond⟩] := by
  sorry

/-- **Without a refuter a healthy checkpoint is suspended** (R12, the ground as
worded; story `healthy-checkpoint-suspended-without-a-refuter`). There are reachable states
`s` and a later `s'` where an open claim names a jointly confirmed rotation and
in `s'` the checkpoint is suspended. -/
theorem followable_checkpoint_suspended_without_a_refuter :
    ∃ s s', Reach s ∧ Steps s s' ∧ ∃ c, s.claim = some c ∧
      jointAt s.kel s.faultBound c.rotation = true ∧ s'.suspended = true := by
  sorry

/-! ## 6. Inversions -/

theorem fresh_ok_iff {s : State} {c : Consumer} {u : Time} {a : Option Attestation}
    {latest : Attestation → Bool} :
    fresh s c u a latest = .ok () ↔
      c.requirement = none ∨
      ∃ r att ks, c.requirement = some r ∧ a = some att ∧
        (∃ t ∈ s.tokens, t.attestation = att) ∧ s.checkpointState = some ks ∧
        att.namesState s.checkpoint ks = true ∧ latest att = true ∧
        r.minCount ≤ att.count ∧ u ≤ att.attestedAt + r.maxAge := by
  sorry

theorem tick_ok_iff {s s' : State} {d : Time} :
    step s (.tick d) = .ok s' ↔ s' = { s with now := s.now + d } := by
  sorry

theorem acceptedBy_ok_iff {ks : KeyState} {rs : List Witness} :
    acceptedBy ks rs = .ok () ↔
      (∀ w ∈ rs, w ∈ ks.witnesses) ∧ rs.Nodup ∧ ks.threshold ≤ rs.length := by
  sorry

theorem rotate_ok_iff {s s' : State} {said : Digest} {next : Key} {ws : List Witness}
    {bt : Nat} {rs : List Witness} :
    step s (.rotate said next ws bt rs) = .ok s' ↔
      (s.kel.any (·.said == said)) = false ∧
      ∃ i ks, latestEstablishment s.kel = some (i, ks) ∧
        acceptedBy ⟨ks.next, next, ws, bt⟩ rs = .ok () ∧
        s' = { s with now := s.now + 1,
                      kel := s.kel ++ [⟨said, s.now + 1, .establishment ⟨ks.next, next, ws, bt⟩, rs⟩],
                      seen := receive s.seen rs (s.kel.length + 1) } := by
  sorry

theorem interact_ok_iff {s s' : State} {said : Digest} {seals : List Seal} {rs : List Witness} :
    step s (.interact said seals rs) = .ok s' ↔
      (s.kel.any (·.said == said)) = false ∧
      ∃ i ks, latestEstablishment s.kel = some (i, ks) ∧ acceptedBy ks rs = .ok () ∧
        s' = { s with now := s.now + 1,
                      kel := s.kel ++ [⟨said, s.now + 1, .interaction seals, rs⟩],
                      seen := receive s.seen rs (s.kel.length + 1) } := by
  sorry

theorem serve_ok_iff {s s' : State} {n : Nat} :
    step s (.serve n) = .ok s' ↔ n ≤ s.kel.length ∧ s' = { s with served := n } := by
  sorry

theorem setPublic_ok_iff {s s' : State} {b : Bool} :
    step s (.setPublic b) = .ok s' ↔ s' = { s with witnessesPublic := b } := by
  sorry

theorem leak_ok_iff {s s' : State} {k : Key} :
    step s (.leak k) = .ok s' ↔
      (∃ e ∈ s.kel, (e.keyState?.map (·.key)) = some k) ∧
      s' = { s with leaked := s.leaked ++ [k] } := by
  sorry

theorem compromise_ok_iff {s s' : State} {w : Witness} :
    step s (.compromise w) = .ok s' ↔ s' = { s with compromised := s.compromised ++ [w] } := by
  sorry

theorem query_ok_iff {s s' : State} {p : Party} {w : Witness} :
    step s (.query p w) = .ok s' ↔
      (p = .controller → s.willing = true) ∧
      (p = .controller ∨ s.witnessesPublic = true) ∧
      ∃ f, factsOf (s.kel.take (seenBy s.seen w)) = some f ∧
        s' = { s with replies := s.replies ++ [⟨p, ⟨w, s.now, f⟩⟩] } := by
  sorry

theorem forge_ok_iff {s s' : State} {w : Witness} {dt : Time} {f : Facts} :
    step s (.forge w dt f) = .ok s' ↔
      w ∈ s.compromised ∧ s' = { s with replies := s.replies ++ [⟨.attacker, ⟨w, dt, f⟩⟩] } := by
  sorry

theorem advance_ok_iff {s s' : State} {p : Party} {to : Seq} :
    step s (.advance p to) = .ok s' ↔
      (p = .controller → s.willing = true) ∧ s.suspended = false ∧ s.checkpoint < to ∧
      (stateAt s.kel to).isSome ∧ jointlyConfirmed s.kel s.faultBound s.checkpoint to = true ∧
      obtains s p (to + 1) = true ∧
      s' = { s with checkpoint := to, claim := none, stakeHeld := 0, slashed := s.slashed ++ slashOf p s.claim } := by
  sorry

theorem suspend_ok_iff {s s' : State} {p : Party} {i : Seq} :
    step s (.suspend p i) = .ok s' ↔
      (p = .controller → s.willing = true) ∧ s.suspended = false ∧ s.claim = none ∧
      nextEstablishment s.kel s.checkpoint = some i ∧
      (∃ ks ks', s.checkpointState = some ks ∧ stateAt s.kel i = some ks' ∧ ks'.key = ks.next) ∧
      obtains s p (i + 1) = true ∧ s' = { s with claim := some ⟨p, i, s.now, s.bond⟩, stakeHeld := s.bond } := by
  sorry

theorem refute_ok_iff {s s' : State} {p : Party} :
    step s (.refute p) = .ok s' ↔
      (p = .controller → s.willing = true) ∧
      ∃ c, s.claim = some c ∧ s.now < c.openedAt + s.window ∧
        jointAt s.kel s.faultBound c.rotation = true ∧ obtains s p (c.rotation + 1) = true ∧
        s' = { s with checkpoint := c.rotation, claim := none, stakeHeld := 0,
                      slashed := s.slashed ++ [⟨c.suspender, p, c.bond⟩] } := by
  sorry

theorem settle_ok_iff {s s' : State} {p : Party} :
    step s (.settle p) = .ok s' ↔
      (p = .controller → s.willing = true) ∧
      ∃ c, s.claim = some c ∧ c.openedAt + s.window ≤ s.now ∧
        s' = { s with claim := none, stakeHeld := 0, suspended := true, settled := some c.rotation,
                      bondHeld := false, payouts := s.payouts ++ [(c.suspender, s.freezeBond + c.bond)] } := by
  sorry

theorem lift_ok_iff {s s' : State} {p : Party} :
    step s (.lift p) = .ok s' ↔
      (p = .controller → s.willing = true) ∧ s.suspended = true ∧
      ∃ i, s.settled = some i ∧ jointAt s.kel s.faultBound i = true ∧
        obtains s p (i + 1) = true ∧
        s' = { s with checkpoint := i, suspended := false, settled := none, bondHeld := true,
                      reposts := s.reposts ++ [(p, s.freezeBond)] } := by
  sorry

theorem mint_ok_iff {s s' : State} {p : Party} {u : Time} {rs : List Reply} :
    step s (.mint p u rs) = .ok s' ↔
      (p = .controller → s.willing = true) ∧ s.now ≤ u ∧
      ∃ r rest ks, rs = r :: rest ∧ (∀ x ∈ rs, (⟨p, x⟩ : Held) ∈ s.replies) ∧
        (rs.map (·.witness)).Nodup ∧ s.checkpointState = some ks ∧
        (∀ x ∈ rs, x.witness ∈ ks.witnesses) ∧ (∀ x ∈ rs, x.facts = r.facts) ∧
        r.facts.ee = s.checkpoint ∧ r.facts.k = ks.key ∧ r.facts.n = ks.next ∧
        (∀ x ∈ rs, x.dt ≤ u) ∧
        s' = { s with tokens := s.tokens ++
          [⟨⟨r.facts.s, r.facts.d, r.facts.ee, r.facts.k, r.facts.n, oldest r rest, rs.length⟩, p⟩] } := by
  sorry

theorem burn_ok_iff {s s' : State} {p : Party} {a : Attestation} :
    step s (.burn p a) = .ok s' ↔
      (p = .controller → s.willing = true) ∧ (⟨a, p⟩ : Token) ∈ s.tokens ∧
      s' = { s with tokens := s.tokens.erase ⟨a, p⟩ } := by
  sorry

theorem spend_ok_iff {s s' : State} {c : Consumer} {p : Party} {k : Key} {u : Time}
    {a : Option Attestation} :
    step s (.spend c p k u a) = .ok s' ↔
      s.suspended = false ∧ s.claim = none ∧ s.now ≤ u ∧ canSign s p k = true ∧
      (∃ ks, s.checkpointState = some ks ∧ ks.key = k) ∧
      fresh s c u a (fun _ => true) = .ok () ∧
      s' = { s with accepted := s.accepted ++ [⟨c, .keys p k, s.now, u, s.checkpoint, a⟩] } := by
  sorry

theorem consume_ok_iff {s s' : State} {c : Consumer} {p : Party} {view : Seq} {q : Query}
    {u : Time} {a : Option Attestation} :
    step s (.consume c p view q u a) = .ok s' ↔
      (p = .controller → s.willing = true) ∧ s.suspended = false ∧ s.now ≤ u ∧ view < s.kel.length ∧
      s.checkpoint ≤ view ∧ laterEstablishment s.kel s.checkpoint view = false ∧
      obtains s p (view + 1) = true ∧ q.holds (s.kel.take (view + 1)) = true ∧
      fresh s c u a (fun att => match c.comparison with
        | .establishment => true
        | .latestEvent => att.namesLatest s.kel view) = .ok () ∧
      s' = { s with accepted := s.accepted ++ [⟨c, .anchor p view q, s.now, u, s.checkpoint, a⟩] } := by
  sorry

end CardanoKeri.Freshness
