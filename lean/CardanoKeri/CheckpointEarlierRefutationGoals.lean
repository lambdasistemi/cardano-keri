import CardanoKeri.CheckpointEarlierRefutation
import CardanoKeri.CheckpointSuspensionGoals
import CardanoKeri.CheckpointEventHistory

/-! # Exploration guarantees: refutation by an earlier rotation

General statements. Concrete witnesses, including the statements that the
accepted guarantees lose, are in
`CardanoKeri.CheckpointEarlierRefutationWitnesses`.

The accepted statements about one accepted action keep their meaning, because
an accepted action runs the accepted step (`accepted_step_unchanged`): the
inversions, `jointBy_iff`, `jointBy_monotone`, `consumers_iff`,
`conviction_during_claim_returns_stake`, `claim_never_shields_duplicity`,
`advance_refutes` and `settlement_enabled`. The statements that quantify over
histories from registration are restated here over histories that include the
new action. -/
namespace CardanoKeri.Checkpoint.EarlierRefutation
open Checkpoint Checkpoint.Suspension Duplicity

variable {p : SParams} {e : SEnv} {t u : Slot} {l : Live} {c : Claim}
  {s next : SState} {f : SFlow} {r : Rotation} {who : Addr} {a : XAction}

/-! ## 1. Two rotations at different sequence numbers are never duplicity -/

/-- Given an accepted context and a rival, when duplicity holds at a position,
then the accepted and the rival rotation have the same sequence number. -/
theorem duplicity_needs_one_sequence_number {epoch sn : Nat} {context : Context}
    {rival : SignedEvent} (dup : duplicityAt epoch sn context rival = true) :
    context.accepted.event.sn = rival.event.sn := by
  exact ((duplicityAt_iff _ _ _ _).mp dup).2.2.2.2.1

/-- Given any two signed rotations of different sequence numbers, when the
two-event definition is asked about them at any position, then they are not
duplicity. -/
theorem different_sequence_numbers_are_not_duplicity {context : Context} {rival : SignedEvent}
    (apart : context.accepted.event.sn ≠ rival.event.sn) :
    duplicity context rival = false ∧ ∀ epoch sn, duplicityAt epoch sn context rival = false := by
  exact ⟨Bool.eq_false_iff.mpr fun h => apart ((duplicity_iff _ _).mp h).2.2.1,
    fun _ _ => Bool.eq_false_iff.mpr fun h => apart (duplicity_needs_one_sequence_number h)⟩

/-- Given a checkpoint conviction read, when it accepts a rival at a position,
then the rival is at that sequence number. -/
theorem conviction_accepts_only_the_tips_sequence_number {env : Env} {epoch sn : Nat}
    (accepts : env.acceptsRival epoch sn = true) :
    ∀ comparison, env.comparison epoch sn = some comparison → comparison.rival.event.sn = sn := by
  intro comparison found
  simp only [Env.acceptsRival, found, Option.map_some, Option.getD_some,
    CheckpointConviction.Comparison.acceptsAt, Bool.and_eq_true, beq_iff_eq] at accepts
  obtain ⟨⟨_, tipSn⟩, valid⟩ := accepts
  obtain ⟨_, _, _, _, same, _⟩ := (CheckpointConviction.accepts_iff _ _).mp valid
  exact same.symm.trans tipSn

/-- Given a live checkpoint and every rival its environment offers being at
another sequence number, when anyone convicts it, from the ordinary, the
claimed or the suspended state, then the spend is refused. -/
theorem conviction_refuses_another_sequence_number {commitment : Commitment}
    (other : ∀ comparison, e.env.comparison l.epoch l.sn = some comparison →
      comparison.rival.event.sn ≠ l.sn) :
    Suspension.stepFn p e (.base (.convict who commitment)) t (.ordinary (.present l)) = none ∧
    Suspension.stepFn p e (.base (.convict who commitment)) t (.claimed l c) = none ∧
    Suspension.stepFn p e (.base (.convict who commitment)) t (.suspended l r) = none := by
  have no : e.env.acceptsRival l.epoch l.sn = false := by
    cases found : e.env.comparison l.epoch l.sn with
    | none => simp [Env.acceptsRival, found]
    | some comparison =>
      exact Bool.eq_false_iff.mpr fun h => other comparison found
        (conviction_accepts_only_the_tips_sequence_number h comparison found)
  have refused : ∀ live : Live, live.epoch = l.epoch → live.sn = l.sn →
      Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t (.present live) = none := by
    intro live epoch sn
    have same : (e.snapshot t).acceptsRival live.epoch live.sn = false := by
      rw [epoch, sn]; exact no
    simp [Checkpoint.stepFn, same]
  simp [Suspension.stepFn, refused l rfl rfl, refused { l with frozen := true } rfl rfl]

/-! ## 2. The chain-side claim check -/

/-- Given the chain-side reading, when a party claims, then the acceptance
conditions are the accepted ones without `follows`. -/
theorem chain_side_claim_iff :
    Suspension.stepFn p (chainSide e) (.suspend r who) t s = some (f, next) ↔
      ∃ live, s = .ordinary (.present live) ∧ live.frozen = false ∧ live.sn < r.sn ∧
        e.opensNext live.epoch live.sn r = true ∧ e.signed r = true ∧
        f = { stakeIn := p.stake } ∧ next = .claimed live ⟨who, r, t, p.stake⟩ := by
  rw [Suspension.Inv.suspend_iff]
  simp [chainSide]

/-! ## The new action -/

private theorem keep_result {env : Env} {target : Seq} :
    Checkpoint.stepFn p.base env (.rotate target .keep who) t (.present l) =
      if env.rotationTo l.epoch l.sn target = true ∧ l.sn < target then
        some ({ hunter := p.base.premium l who }, .present (l.rotated p.base target))
      else none := by
  by_cases paid : p.base.P ≤ l.pool <;>
    simp [Checkpoint.stepFn, Env.bondOpOk, Live.rotated, Params.premium, paid]

/-- Given any state, when a rotation is presented as an earlier refutation,
then exactly an open claim, a rotation strictly between the tip and the
claimed one that opens the committed next keys, is signed and is jointly
confirmed advances the checkpoint and splits the stake as a refutation does. -/
theorem refuteEarlier_iff :
    stepFn p e (.refuteEarlier r who) t s = some (f, next) ↔
      ∃ live claim, s = .claimed live claim ∧ live.sn < r.sn ∧ r.sn < claim.rotation.sn ∧
        e.opensNext live.epoch live.sn r = true ∧ e.signed r = true ∧ e.jointBy t live r = true ∧
        f = { base := { hunter := p.base.premium live who },
              stakeOut := some (who, claim.stake - p.treasuryAmount),
              donation := p.treasuryAmount } ∧
        next = .ordinary (.present (live.rotated p.base r.sn)) := by
  cases s with
  | claimed live claim =>
    simp [stepFn, refuteEarlier, guard, keep_result, SEnv.jointBy]
    split <;> simp [failure] <;> (try split) <;> grind
  | _ => simp [stepFn]

/-- Given an accepted action, when the variant runs it, then it is the
accepted step, on every state. -/
theorem accepted_step_unchanged {action : SAction} :
    stepFn p e (.accepted action) t s = Suspension.stepFn p e action t s := by
  cases s <;> rfl

/-- Given a state the accepted machine reaches, then the variant reaches it. -/
theorem accepted_reachable (reach : Suspension.Reachable p e s) : Reachable p e s := by
  obtain ⟨h, done⟩ := reach
  have same : ∀ (h : Suspension.History) (t : Slot) (s : SState),
      replay p e t s (h.map fun (u, a) => (u, XAction.accepted a)) = Suspension.replay p e t s h := by
    intro h
    induction h with
    | nil => intro t s; rfl
    | cons pair rest ih =>
      intro t s
      obtain ⟨u, a⟩ := pair
      simp [replay, Suspension.replay, accepted_step_unchanged, ih]
  exact ⟨_, (same h _ _).trans done⟩

/-- Given a trace prefix, when another spend precedes a suffix, then time is
ordered, that spend succeeds and replay continues at its output. -/
theorem replay_cons_iff {rest : History} :
    replay p e t s ((u, a) :: rest) = some next ↔
      t ≤ u ∧ ∃ flow out,
        stepFn p e a u s = some (flow, out) ∧ replay p e u out rest = some next := by
  simp only [replay]
  by_cases time : t ≤ u <;> simp [guard, time, Option.bind_eq_some_iff]

/-! ## 3b. Soundness for claimants who claim the first following rotation -/

/-- The sequence numbers of the establishment events of one event log. -/
def establishmentSns : EventHistory → List Nat
  | .inception event _ => [event.event.sn]
  | .rotation previous event => event.event.sn :: establishmentSns previous

/-- The single-log premise: every rotation that is ever jointly confirmed over
this tip is an establishment event of this one log. A witness quorum receipts
only the events of the one log. -/
def SingleLog (e : SEnv) (l : Live) (log : EventHistory) : Prop :=
  ∀ t r, e.jointBy t l r = true → r.sn ∈ establishmentSns log

/-- The claimed sequence number is the first establishment event of the log
after the tip: interaction events may lie between, establishment events may
not. -/
def FirstAfter (log : EventHistory) (tip claimed : Seq) : Prop :=
  claimed ∈ establishmentSns log ∧ tip < claimed ∧
    ∀ s ∈ establishmentSns log, tip < s → claimed ≤ s

/-- Given one log and a claim on the first establishment event after the tip,
when anyone presents an earlier refutation, at any time and with any rotation,
then it is refused. -/
theorem single_log_refuses_earlier_refutation {log : EventHistory}
    (one : SingleLog e l log) (first : FirstAfter log l.sn c.rotation.sn) :
    stepFn p e (.refuteEarlier r who) t (.claimed l c) = none := by
  cases ran : stepFn p e (.refuteEarlier r who) t (.claimed l c) with
  | none => rfl
  | some pair =>
    obtain ⟨live, claim, eq, after, before, _, _, joint, _⟩ :=
      (refuteEarlier_iff (f := pair.1) (next := pair.2)).mp ran
    cases eq
    exact absurd before (Nat.not_lt_of_ge (first.2.2 r.sn (one t r joint) after))

/-! ## 3. The bound -/

/-- Given any claim, when the earlier refutation presents a rotation at or
below the tip, or at or above the claimed sequence number, then it is
refused. -/
theorem refuteEarlier_refuses_outside_the_interval
    (outside : r.sn ≤ l.sn ∨ c.rotation.sn ≤ r.sn) :
    stepFn p e (.refuteEarlier r who) t (.claimed l c) = none := by
  cases ran : stepFn p e (.refuteEarlier r who) t (.claimed l c) with
  | none => rfl
  | some pair =>
    obtain ⟨live, claim, eq, after, before, _⟩ :=
      (refuteEarlier_iff (f := pair.1) (next := pair.2)).mp ran
    cases eq
    rcases outside with low | high
    · exact absurd after (Nat.not_lt_of_ge low)
    · exact absurd before (Nat.not_lt_of_ge high)

/-! ## 3c. The accepted guarantees over histories with the new action -/

/- The invariant of the accepted machine, carried over the new action. A lower
bound tracks the installed position after a refutation. -/
private def backed (e : SEnv) (l : Live) (r : Rotation) : Prop :=
  l.frozen = false ∧ l.sn < r.sn ∧ e.follows l.epoch l.sn r = true ∧
  e.opensNext l.epoch l.sn r = true ∧ e.signed r = true

private def valid (p : SParams) (e : SEnv) (n : Seq) : SState → Prop
  | .ordinary .absent => n = 0
  | .ordinary (.present live) => n ≤ live.sn
  | .ordinary _ => True
  | .claimed live claim => n ≤ live.sn ∧ backed e live claim.rotation ∧ claim.stake = p.stake
  | .suspended live rot => n ≤ live.sn ∧ backed e live rot

private theorem valid_step {n : Seq} (v : valid p e n s)
    (ok : stepFn p e a t s = some (f, next)) : valid p e n next := by
  cases a with
  | refuteEarlier rotation payee =>
    obtain ⟨live, claim, rfl, after, _, _, _, _, _, rfl⟩ := refuteEarlier_iff.mp ok
    exact Nat.le_trans v.1 (Nat.le_of_lt after)
  | accepted a =>
    rw [accepted_step_unchanged] at ok
    cases a with
    | suspend =>
      obtain ⟨live, rfl, hf, hs, h1, h2, h3, _, rfl⟩ := Suspension.Inv.suspend_iff.mp ok
      exact ⟨v, ⟨hf, hs, h1, h2, h3⟩, rfl⟩
    | refute =>
      obtain ⟨live, claim, rfl, rfl, hs, _, _, rfl⟩ := Suspension.Inv.refute_iff.mp ok
      exact Nat.le_trans v.1 (Nat.le_of_lt hs)
    | settle =>
      obtain ⟨live, claim, rfl, _, _, rfl⟩ := Suspension.Inv.settle_iff.mp ok
      exact ⟨v.1, v.2.1⟩
    | lift =>
      obtain ⟨live, rfl, hs, _, _, rfl⟩ := Suspension.Inv.lift_iff.mp ok
      exact Nat.le_trans v.1 (Nat.le_of_lt hs)
    | base act =>
      cases s with
      | ordinary =>
        obtain ⟨flow, out, step, _, rfl⟩ := Suspension.Inv.ordinary_iff.mp ok
        cases step <;> simp [valid] at v ⊢ <;> omega'
      | claimed live claim =>
        obtain ⟨flow, out, step, effects⟩ := Suspension.Inv.claimed_base_iff.mp ok
        cases act with
        | rotate target op payee =>
          obtain ⟨_, _, _, rfl⟩ := effects
          cases step <;> exact Nat.le_trans v.1 (Nat.le_of_lt (by assumption))
        | topUp | poison =>
          obtain ⟨_, rfl, _, rfl⟩ := effects
          cases step <;> exact v
        | convict =>
          obtain ⟨_, rfl⟩ := effects
          cases step
          trivial
        | register | freeze => exact effects.elim
      | suspended live rot =>
        have effects := Suspension.Inv.suspended_base_iff.mp ok
        cases act <;> simp only at effects <;> try contradiction
        all_goals
          obtain ⟨flow, out, step, _, rfl⟩ := effects
          cases step <;> first | exact v | trivial

private theorem valid_replay {n : Seq} {h : History} (v : valid p e n s)
    (done : replay p e t s h = some next) : valid p e n next := by
  induction h generalizing t s with
  | nil => simp [replay] at done; subst next; exact v
  | cons pair _ ih =>
    obtain ⟨_, _, _, step, tail⟩ := replay_cons_iff.mp done
    exact ih (valid_step v step) tail

private theorem valid_reachable (reach : Reachable p e s) : valid p e 0 s := by
  obtain ⟨_, done⟩ := reach
  exact valid_replay (s := .ordinary .absent) rfl done

/-- Given a reachable claim, when the checkpoint is read, then it still holds
the creation stake and B against the authentic next rotation. -/
theorem open_claim_backed (reach : Reachable p e (.claimed l c)) :
    l.frozen = false ∧ l.sn < c.rotation.sn ∧
    e.follows l.epoch l.sn c.rotation = true ∧ e.opensNext l.epoch l.sn c.rotation = true ∧
    e.signed c.rotation = true ∧ c.stake = p.stake ∧
    (SState.claimed l c).stakeHeld = p.stake ∧ (SState.claimed l c).bHeld p = p.base.B := by
  obtain ⟨_, ⟨hf, hs, h1, h2, h3⟩, stake⟩ := valid_reachable reach
  exact ⟨hf, hs, h1, h2, h3, stake, stake, by simp [SState.bHeld, SState.checkpoint,
    State.bHeld, Live.bHeld, hf]⟩

/-- Given a reachable suspension, when its output is read, then the event is
authentic, B and stake have left, and the original deposit remains. -/
theorem suspended_backed (reach : Reachable p e (.suspended l r)) :
    l.frozen = false ∧ l.sn < r.sn ∧ e.follows l.epoch l.sn r = true ∧
    e.opensNext l.epoch l.sn r = true ∧ e.signed r = true ∧
    (SState.suspended l r).stakeHeld = 0 ∧ (SState.suspended l r).bHeld p = 0 ∧
    (SState.suspended l r).held p = p.base.D + l.pool := by
  obtain ⟨_, hf, hs, h1, h2, h3⟩ := valid_reachable reach
  exact ⟨hf, hs, h1, h2, h3, rfl, rfl, by simp [SState.held, SState.checkpoint,
    SState.stakeHeld, SState.bHeld, State.poolHeld, State.dregHeld]⟩

/-- Given any reachable output, when inspecting its stake, then only an open
claim holds it. -/
theorem stake_iff_claim (reach : Reachable p e s) :
    (0 < s.stakeHeld ↔ ∃ live claim, s = .claimed live claim) ∧
      (s.stakeHeld = 0 ∨ s.stakeHeld = p.stake) := by
  cases s with
  | claimed live claim =>
    have stake := (valid_reachable reach).2.2
    simp [SState.stakeHeld, stake, Nat.lt_of_lt_of_le p.htreasury p.hcovered]
  | _ => simp [SState.stakeHeld]

/-- Given the claimed event's receipts, when any party submits them before
settlement, even after maturity, then it advances and takes what the treasury
does not. -/
theorem refuter_wins (reach : Reachable p e (.claimed l c))
    (joint : e.jointBy t l c.rotation = true) (payee : Addr) :
    stepFn p e (.accepted (.refute c.rotation payee)) t (.claimed l c) =
      some ({ base := { hunter := p.base.premium l payee },
              stakeOut := some (payee, p.stake - p.treasuryAmount),
              donation := p.treasuryAmount },
            .ordinary (.present (l.rotated p.base c.rotation.sn))) := by
  obtain ⟨_, h, stake⟩ := valid_reachable reach
  rw [accepted_step_unchanged]
  exact Suspension.Inv.refute_iff.mpr ⟨l, c, rfl, rfl, h.2.1, joint, by rw [stake], rfl⟩

/-- Given an earlier rotation inside the interval, committed, signed and
jointly confirmed, when anyone submits it before settlement, even after
maturity, then it refutes the claim and takes what the treasury does not. -/
theorem earlier_refuter_wins (reach : Reachable p e (.claimed l c))
    (after : l.sn < r.sn) (before : r.sn < c.rotation.sn)
    (opens : e.opensNext l.epoch l.sn r = true) (signs : e.signed r = true)
    (joint : e.jointBy t l r = true) (payee : Addr) :
    stepFn p e (.refuteEarlier r payee) t (.claimed l c) =
      some ({ base := { hunter := p.base.premium l payee },
              stakeOut := some (payee, p.stake - p.treasuryAmount),
              donation := p.treasuryAmount },
            .ordinary (.present (l.rotated p.base r.sn))) := by
  have stake := (valid_reachable reach).2.2
  exact refuteEarlier_iff.mpr
    ⟨l, c, rfl, after, before, opens, signs, joint, by rw [stake], rfl⟩

/-- Given a claim, when it is resolved by a refutation of the claimed rotation
or an advance to it, then no later history can settle it, even after another
claim. The new action is not one of those two; what it leaves is stated in
`earlier_refuted_rotation_can_be_claimed_again`. -/
theorem refuted_claim_never_settles {rest : History} {out : SState}
    (how : a = .accepted (.refute c.rotation who) ∨
      ∃ op, a = .accepted (.base (.rotate c.rotation.sn op who)))
    (ok : stepFn p e a t (.claimed l c) = some (f, next))
    (later : replay p e t next rest = some out) :
    (∀ live, out ≠ .suspended live c.rotation) ∧
    (∀ live claim, out = .claimed live claim → c.rotation.sn < claim.rotation.sn) := by
  have start : valid p e c.rotation.sn next := by
    rcases how with rfl | ⟨op, rfl⟩
    · rw [accepted_step_unchanged] at ok
      obtain ⟨live, claim, eq, _, _, _, _, rfl⟩ := Suspension.Inv.refute_iff.mp ok
      exact Nat.le_refl _
    · rw [accepted_step_unchanged] at ok
      obtain ⟨flow, live, step, _, _, _, rfl⟩ := Suspension.Inv.claimed_base_iff.mp ok
      cases step <;> exact Nat.le_refl _
  have bound := valid_replay start later
  constructor
  · intro live eq
    subst out
    exact Nat.not_lt_of_ge bound.1 bound.2.2.1
  · intro live claim eq
    subst out
    exact Nat.lt_of_le_of_lt bound.1 bound.2.1.2.1

/-- From an ordinary state a successful step stays ordinary or opens a claim. -/
private theorem ordinary_successor {st : State}
    (ok : stepFn p e a t (.ordinary st) = some (f, next)) :
    (∃ st', next = .ordinary st') ∨
      ∃ rot who, a = .accepted (.suspend rot who) ∧ ∃ live claim, next = .claimed live claim := by
  cases a with
  | refuteEarlier => simp [stepFn] at ok
  | accepted a =>
    rw [accepted_step_unchanged] at ok
    cases a with
    | suspend rot who =>
      obtain ⟨live, _, _, _, _, _, _, _, rfl⟩ := Suspension.Inv.suspend_iff.mp ok
      exact .inr ⟨rot, who, rfl, _, _, rfl⟩
    | base act =>
      obtain ⟨_, out, _, _, rfl⟩ := Suspension.Inv.ordinary_iff.mp ok
      exact .inl ⟨out, rfl⟩
    | refute => simp [Suspension.Inv.refute_iff] at ok
    | settle => simp [Suspension.Inv.settle_iff] at ok
    | lift => simp [Suspension.Inv.lift_iff] at ok

/-- From a claim a successful step is the settlement, or leaves a claim or an
ordinary state. -/
private theorem claimed_successor (ok : stepFn p e a t (.claimed l c) = some (f, next)) :
    a = .accepted .settle ∨ (∃ live, next = .claimed live c) ∨ ∃ st, next = .ordinary st := by
  cases a with
  | refuteEarlier =>
    obtain ⟨_, _, _, _, _, _, _, _, _, rfl⟩ := refuteEarlier_iff.mp ok
    exact .inr (.inr ⟨_, rfl⟩)
  | accepted a =>
    cases a with
    | settle => exact .inl rfl
    | suspend => rw [accepted_step_unchanged] at ok; simp [Suspension.Inv.suspend_iff] at ok
    | lift => rw [accepted_step_unchanged] at ok; simp [Suspension.Inv.lift_iff] at ok
    | refute =>
      rw [accepted_step_unchanged] at ok
      obtain ⟨_, _, _, _, _, _, _, rfl⟩ := Suspension.Inv.refute_iff.mp ok
      exact .inr (.inr ⟨_, rfl⟩)
    | base act =>
      rw [accepted_step_unchanged] at ok
      obtain ⟨_, out, _, effects⟩ := Suspension.Inv.claimed_base_iff.mp ok
      cases act with
      | rotate => exact .inr (.inr ⟨_, effects.2.2.2⟩)
      | topUp | poison =>
        obtain ⟨live, _, _, rfl⟩ := effects
        exact .inr (.inl ⟨live, rfl⟩)
      | convict => exact .inr (.inr ⟨_, effects.2⟩)
      | register | freeze => exact effects.elim

/-- Given an ordinary checkpoint, when a later history reaches a suspension,
then someone opened a new claim, with a new stake, and settled it. -/
theorem suspension_from_ordinary_needs_a_new_claim {st : State} {h : History}
    (done : replay p e t (.ordinary st) h = some (.suspended l r)) :
    (∃ slot rotation suspender, (slot, XAction.accepted (.suspend rotation suspender)) ∈ h) ∧
      ∃ slot, (slot, XAction.accepted .settle) ∈ h := by
  have key : ∀ (h : History) (t : Slot) (s : SState),
      replay p e t s h = some (.suspended l r) →
      match s with
      | .ordinary _ =>
          (∃ slot rotation suspender, (slot, XAction.accepted (.suspend rotation suspender)) ∈ h) ∧
            ∃ slot, (slot, XAction.accepted .settle) ∈ h
      | .claimed .. => ∃ slot, (slot, XAction.accepted .settle) ∈ h
      | .suspended .. => True := by
    intro h
    induction h with
    | nil =>
      intro t s done
      simp [replay] at done
      subst s
      trivial
    | cons pair rest ih =>
      intro t s done
      obtain ⟨u, act⟩ := pair
      obtain ⟨_, flow, out, step, tail⟩ := replay_cons_iff.mp done
      have next := ih u out tail
      cases s with
      | suspended => trivial
      | ordinary st =>
        rcases ordinary_successor step with ⟨st', rfl⟩ | ⟨rot, who, rfl, live, claim, rfl⟩
        · obtain ⟨⟨slot, rot, who, claimed⟩, slot', settled⟩ := next
          exact ⟨⟨slot, rot, who, List.mem_cons_of_mem _ claimed⟩,
            slot', List.mem_cons_of_mem _ settled⟩
        · obtain ⟨slot, settled⟩ := next
          exact ⟨⟨u, rot, who, List.mem_cons_self⟩, slot, List.mem_cons_of_mem _ settled⟩
      | claimed live claim =>
        rcases claimed_successor step with rfl | ⟨live', rfl⟩ | ⟨st', rfl⟩
        · exact ⟨u, List.mem_cons_self⟩
        · obtain ⟨slot, settled⟩ := next
          exact ⟨slot, List.mem_cons_of_mem _ settled⟩
        · obtain ⟨_, slot, settled⟩ := next
          exact ⟨slot, List.mem_cons_of_mem _ settled⟩
  exact key h t (.ordinary st) done

private theorem enters_suspension
    (ok : stepFn p e a t s = some (f, .suspended l r)) :
    (∃ live, s = .suspended live r) ∨
    (∃ claim, s = .claimed l claim ∧ a = .accepted .settle ∧ claim.rotation = r ∧
      claim.openedAt + p.window ≤ t) := by
  cases a with
  | refuteEarlier =>
    obtain ⟨_, _, _, _, _, _, _, _, _, eq⟩ := refuteEarlier_iff.mp ok
    cases eq
  | accepted a =>
    rw [accepted_step_unchanged] at ok
    cases a with
    | settle =>
      obtain ⟨live, claim, rfl, time, _, eq⟩ := Suspension.Inv.settle_iff.mp ok
      cases eq
      exact .inr ⟨claim, rfl, rfl, rfl, time⟩
    | suspend => simp [Suspension.Inv.suspend_iff] at ok
    | refute => simp [Suspension.Inv.refute_iff] at ok
    | lift => simp [Suspension.Inv.lift_iff] at ok
    | base act =>
      cases s with
      | ordinary => simp [Suspension.Inv.ordinary_iff] at ok
      | claimed =>
        obtain ⟨_, _, _, effect⟩ := Suspension.Inv.claimed_base_iff.mp ok
        cases act <;> simp at effect
      | suspended =>
        have effect := Suspension.Inv.suspended_base_iff.mp ok
        cases act <;> simp at effect <;> grind

private theorem settlement_prefix {h : History}
    (done : replay p e t s h = some (.suspended l r)) :
    (∃ live, s = .suspended live r) ∨
    ∃ before after slot live claim,
      h = before ++ (slot, XAction.accepted .settle) :: after ∧
      replay p e t s before = some (.claimed live claim) ∧
      claim.rotation = r ∧ claim.openedAt + p.window ≤ slot ∧
      replay p e slot (.suspended live r) after = some (.suspended l r) := by
  induction h generalizing t s with
  | nil =>
    simp [replay] at done
    exact .inl ⟨l, done⟩
  | cons pair rest ih =>
    obtain ⟨u, act⟩ := pair
    obtain ⟨time, flow, out, step, tail⟩ := replay_cons_iff.mp done
    rcases ih tail with ⟨live, rfl⟩ | ⟨before, after, slot, live, claim, rfl, pre, named, age, post⟩
    · rcases enters_suspension step with prior | ⟨claim, rfl, rfl, named, age⟩
      · exact .inl prior
      · exact .inr ⟨[], rest, u, live, claim, rfl, rfl, named, age, tail⟩
    · exact .inr ⟨(u, act) :: before, after, slot, live, claim, rfl,
        replay_cons_iff.mpr ⟨time, flow, out, step, pre⟩, named, age, post⟩

/-- Given an ordered history from registration, when suspension is observed,
then a real claim matured and settled on that history. -/
theorem suspension_only_by_settlement {h : History}
    (done : replay p e 0 (.ordinary .absent) h = some (.suspended l r)) :
    ∃ before after slot live claim,
      h = before ++ (slot, XAction.accepted .settle) :: after ∧
      replay p e 0 (.ordinary .absent) before = some (.claimed live claim) ∧
      claim.rotation = r ∧ claim.openedAt + p.window ≤ slot ∧
      replay p e slot (.suspended live r) after = some (.suspended l r) := by
  exact (settlement_prefix done).resolve_left (by simp)

/-- Given a suspension, when anyone brings the late receipts, then the
checkpoint follows the rotation, with B restored and no second payout. -/
theorem late_receipts_lift (reach : Reachable p e (.suspended l r))
    (joint : e.jointBy t l r = true) (payee : Addr) :
    stepFn p e (.accepted (.lift r payee)) t (.suspended l r) =
      some ({ base := { bIn := p.base.B, hunter := p.base.premium l payee } },
            .ordinary (.present (l.rotated p.base r.sn))) := by
  rw [accepted_step_unchanged]
  exact Suspension.Inv.lift_iff.mpr ⟨l, rfl, (valid_reachable reach).2.2.1, joint, rfl, rfl⟩

private theorem ordinary_value {env : Env} {act : Action} {st out : State} {flow : Flow}
    (step : Step p.base env act t st flow out) :
    (SState.ordinary st).held p + ({ base := flow } : SFlow).funded =
      (SState.ordinary out).held p + ({ base := flow } : SFlow).paid := by
  obtain ⟨dep, bond, pool⟩ := T6_component_conservation _ _ step
  simp [SState.held, SState.checkpoint, SState.bHeld, SState.stakeHeld,
    SFlow.paid, SFlow.funded, paymentValue]
  omega'

local macro "balance_step" : tactic =>
  `(tactic| (simp [SState.held, SState.checkpoint, SState.stakeHeld, SState.bHeld,
    SFlow.funded, SFlow.paid, paymentValue, Payment?.dreg, Payment?.b, Payment?.pool,
    State.dregHeld, State.bHeld, State.poolHeld, Live.bHeld, Live.rotated, Params.premium] <;>
    (try simp_all [Payment?.dreg, Payment?.b, Payment?.pool]) <;> omega'))

/-- Given a reachable spend, when it succeeds, then all locked and paid value
balances. -/
theorem value_conserved (reach : Reachable p e s)
    (ok : stepFn p e a t s = some (f, next)) :
    s.held p + f.funded = next.held p + f.paid := by
  cases a with
  | refuteEarlier rotation payee =>
    obtain ⟨live, claim, rfl, _, _, _, _, _, rfl, rfl⟩ := refuteEarlier_iff.mp ok
    have unfrozen := (open_claim_backed reach).1
    have stake := (open_claim_backed reach).2.2.2.2.2.1
    have covered := p.hcovered
    by_cases paid : p.base.P ≤ live.pool <;>
      simp only [Live.rotated, Params.premium, paid, ↓reduceIte] <;> balance_step
  | accepted a =>
    rw [accepted_step_unchanged] at ok
    cases a with
    | suspend =>
      obtain ⟨live, rfl, _, _, _, _, _, rfl, rfl⟩ := Suspension.Inv.suspend_iff.mp ok
      balance_step
    | settle =>
      obtain ⟨live, claim, rfl, _, rfl, rfl⟩ := Suspension.Inv.settle_iff.mp ok
      have unfrozen := (open_claim_backed reach).1
      balance_step
    | refute =>
      obtain ⟨live, claim, rfl, _, _, _, rfl, rfl⟩ := Suspension.Inv.refute_iff.mp ok
      have unfrozen := (open_claim_backed reach).1
      have stake := (open_claim_backed reach).2.2.2.2.2.1
      have covered := p.hcovered
      by_cases paid : p.base.P ≤ live.pool <;>
        simp only [Live.rotated, Params.premium, paid, ↓reduceIte] <;> balance_step
    | lift =>
      obtain ⟨live, rfl, _, _, rfl, rfl⟩ := Suspension.Inv.lift_iff.mp ok
      have unfrozen := (suspended_backed reach).1
      by_cases paid : p.base.P ≤ live.pool <;>
        simp only [Live.rotated, Params.premium, paid, ↓reduceIte] <;> balance_step
    | base act =>
      cases s with
      | ordinary =>
        obtain ⟨flow, out, step, rfl, rfl⟩ := Suspension.Inv.ordinary_iff.mp ok
        exact ordinary_value step
      | claimed live claim =>
        have unfrozen := (open_claim_backed reach).1
        have stake := (open_claim_backed reach).2.2.2.2.2.1
        have covered := p.hcovered
        obtain ⟨flow, out, step, effects⟩ := Suspension.Inv.claimed_base_iff.mp ok
        cases act with
        | rotate =>
          obtain ⟨_, _, rfl, rfl⟩ := effects
          cases step <;> balance_step
        | topUp | poison =>
          obtain ⟨_, rfl, rfl, rfl⟩ := effects
          cases step <;> balance_step
        | convict =>
          obtain ⟨rfl, rfl⟩ := effects
          cases step
          balance_step
        | register | freeze => exact effects.elim
      | suspended =>
        have effects := Suspension.Inv.suspended_base_iff.mp ok
        cases act <;> simp only at effects <;> try contradiction
        all_goals
          obtain ⟨flow, out, step, rfl, rfl⟩ := effects
          cases step <;> balance_step

/-- Given a reachable claim, when any spend of it succeeds, then either the
same claim stays and no stake moves, or the whole stake leaves in that spend:
split between a refuting or advancing party and the treasury, to the suspender
at settlement, or to the suspender at conviction. The earlier refutation is a
third way of splitting it. -/
theorem stake_never_lost_silently (reach : Reachable p e (.claimed l c))
    (ok : stepFn p e a t (.claimed l c) = some (f, next)) :
    f.stakeIn = 0 ∧
    ((∃ live, next = .claimed live c ∧ f.stakeOut = none ∧ f.donation = 0) ∨
     (next.stakeHeld = 0 ∧ c.stake = p.stake ∧
       ((∃ payee, (a = .accepted (.refute c.rotation payee) ∨
             (∃ op, a = .accepted (.base (.rotate c.rotation.sn op payee))) ∨
             (∃ earlier : Rotation, earlier.sn < c.rotation.sn ∧ a = .refuteEarlier earlier payee)) ∧
           f.donation = p.treasuryAmount ∧
           f.stakeOut = some (payee, c.stake - f.donation) ∧ c.stake - f.donation + f.donation = c.stake) ∨
        (a = .accepted .settle ∧ f.stakeOut = some (c.suspender, c.stake) ∧ f.donation = 0) ∨
        (∃ payee commitment, a = .accepted (.base (.convict payee commitment)) ∧
          f.stakeOut = some (c.suspender, c.stake) ∧ f.donation = 0)))) := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.2.1
  have covered := p.hcovered
  have split : c.stake - p.treasuryAmount + p.treasuryAmount = c.stake := by omega'
  cases a with
  | refuteEarlier rotation payee =>
    obtain ⟨_, _, eq, _, before, _, _, _, rfl, rfl⟩ := refuteEarlier_iff.mp ok
    cases eq
    exact ⟨rfl, .inr ⟨rfl, stake, .inl ⟨payee, .inr (.inr ⟨rotation, before, rfl⟩),
      rfl, rfl, split⟩⟩⟩
  | accepted a =>
    rw [accepted_step_unchanged] at ok
    cases a with
    | suspend => simp [Suspension.Inv.suspend_iff] at ok
    | lift => simp [Suspension.Inv.lift_iff] at ok
    | refute rotation payee =>
      obtain ⟨_, _, eq, named, _, _, rfl, rfl⟩ := Suspension.Inv.refute_iff.mp ok
      cases eq
      subst named
      exact ⟨rfl, .inr ⟨rfl, stake, .inl ⟨payee, .inl rfl, rfl, rfl, split⟩⟩⟩
    | settle =>
      obtain ⟨_, _, eq, _, rfl, rfl⟩ := Suspension.Inv.settle_iff.mp ok
      cases eq
      exact ⟨rfl, .inr ⟨rfl, stake, .inr (.inl ⟨rfl, rfl, rfl⟩)⟩⟩
    | base act =>
      obtain ⟨flow, out, _, effects⟩ := Suspension.Inv.claimed_base_iff.mp ok
      cases act with
      | rotate target op payee =>
        obtain ⟨rfl, _, rfl, rfl⟩ := effects
        exact ⟨rfl, .inr ⟨rfl, stake, .inl ⟨payee, .inr (.inl ⟨op, rfl⟩), rfl, rfl, split⟩⟩⟩
      | topUp | poison =>
        obtain ⟨live, _, rfl, rfl⟩ := effects
        exact ⟨rfl, .inl ⟨live, rfl, rfl, rfl⟩⟩
      | convict payee commitment =>
        obtain ⟨rfl, rfl⟩ := effects
        exact ⟨rfl, .inr ⟨rfl, stake, .inr (.inr ⟨payee, commitment, rfl, rfl, rfl⟩)⟩⟩
      | register | freeze => exact effects.elim

/-- Given a reachable claim, when a spend refutes it, by the claimed rotation,
by an advance to it or by an earlier rotation, then the treasury amount, which
is more than nothing, is donated and the refuter gets exactly the rest. -/
theorem refuted_stake_split (reach : Reachable p e (.claimed l c))
    (how : a = .accepted (.refute c.rotation who) ∨
      (∃ op, a = .accepted (.base (.rotate c.rotation.sn op who))) ∨
      (∃ earlier : Rotation, a = .refuteEarlier earlier who))
    (ok : stepFn p e a t (.claimed l c) = some (f, next)) :
    f.donation = p.treasuryAmount ∧ 0 < f.donation ∧
    f.stakeOut = some (who, p.stake - p.treasuryAmount) ∧
    p.stake - p.treasuryAmount + f.donation = p.stake ∧
    ∀ w : Singular.World, (f.donate w).treasury = w.treasury + p.treasuryAmount := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.2.1
  have covered := p.hcovered
  have positive := p.htreasury
  have paid : f.stakeOut = some (who, c.stake - p.treasuryAmount) ∧
      f.donation = p.treasuryAmount := by
    rcases how with rfl | ⟨op, rfl⟩ | ⟨earlier, rfl⟩
    · rw [accepted_step_unchanged] at ok
      obtain ⟨_, _, eq, _, _, _, rfl, _⟩ := Suspension.Inv.refute_iff.mp ok
      cases eq
      exact ⟨rfl, rfl⟩
    · rw [accepted_step_unchanged] at ok
      have split := Suspension.advance_refutes ok
      exact ⟨split.2.2.1, split.2.2.2.1⟩
    · obtain ⟨_, _, eq, _, _, _, _, _, rfl, _⟩ := refuteEarlier_iff.mp ok
      cases eq
      exact ⟨rfl, rfl⟩
  refine ⟨paid.2, by omega', by rw [paid.1, stake], by omega', fun w => ?_⟩
  simp only [SFlow.donate, paid.2]

/- What a claimant who splits its own stake receives, beside what the same
rotation pays it with no claim open. -/
private theorem self_cost {plain : Flow} {out : State} {target : Seq} {op : BondOp}
    (stake : c.stake = p.stake)
    (ran : Checkpoint.stepFn p.base (e.snapshot t) (.rotate target op c.suspender) t
      (.present l) = some (plain, out)) :
    ∃ plain' out',
      stepFn p e (.accepted (.base (.rotate target op c.suspender))) t
        (.ordinary (.present l)) = some (plain', out') ∧
      SFlow.receivedBy
          ⟨plain, 0, some (c.suspender, c.stake - p.treasuryAmount), p.treasuryAmount⟩ c.suspender =
        plain'.receivedBy c.suspender + (p.stake - p.treasuryAmount) ∧
      plain'.receivedBy c.suspender + c.stake =
        SFlow.receivedBy
          ⟨plain, 0, some (c.suspender, c.stake - p.treasuryAmount), p.treasuryAmount⟩
          c.suspender + p.treasuryAmount ∧
      0 < p.treasuryAmount := by
  have covered := p.hcovered
  have positive := p.htreasury
  have receipt : SFlow.receivedBy
        ⟨plain, 0, some (c.suspender, c.stake - p.treasuryAmount), p.treasuryAmount⟩
        c.suspender =
      SFlow.receivedBy { base := plain } c.suspender + (p.stake - p.treasuryAmount) := by
    simp [SFlow.receivedBy, stake]
  refine ⟨{ base := plain }, .ordinary out, by simp [stepFn, Suspension.stepFn, ran], receipt,
    ?_, positive⟩
  rw [receipt]
  omega'

/-- Given a reachable claim, when the claimant refutes it or advances past it
with the claimed rotation, then it ends worse off than never claiming by
exactly the treasury amount. -/
theorem self_refutation_costs {op : BondOp} (reach : Reachable p e (.claimed l c))
    (how : a = .accepted (.refute c.rotation c.suspender) ∧ op = .keep ∨
      a = .accepted (.base (.rotate c.rotation.sn op c.suspender)))
    (ok : stepFn p e a t (.claimed l c) = some (f, next)) :
    ∃ plain out,
      stepFn p e (.accepted (.base (.rotate c.rotation.sn op c.suspender))) t
        (.ordinary (.present l)) = some (plain, out) ∧
      f.receivedBy c.suspender = plain.receivedBy c.suspender + (p.stake - p.treasuryAmount) ∧
      plain.receivedBy c.suspender + c.stake = f.receivedBy c.suspender + p.treasuryAmount ∧
      0 < p.treasuryAmount := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.2.1
  have paid : ∃ plain out,
      Checkpoint.stepFn p.base (e.snapshot t) (.rotate c.rotation.sn op c.suspender) t
        (.present l) = some (plain, out) ∧
      f = ⟨plain, 0, some (c.suspender, c.stake - p.treasuryAmount), p.treasuryAmount⟩ := by
    have spent : advance p e t l c c.rotation.sn op c.suspender = some (f, next) := by
      rcases how with ⟨rfl, rfl⟩ | rfl
      · simpa [stepFn, Suspension.stepFn] using ok
      · simpa [stepFn, Suspension.stepFn] using ok
    cases h : Checkpoint.stepFn p.base (e.snapshot t)
        (.rotate c.rotation.sn op c.suspender) t (.present l) with
    | none => simp [advance, h, guard] at spent
    | some pair =>
      rcases pair with ⟨plain, out⟩
      refine ⟨plain, out, rfl, ?_⟩
      simp [advance, h, guard] at spent
      split at spent <;> simp [failure] at spent
      exact spent.1.symm
  obtain ⟨plain, out, ran, rfl⟩ := paid
  exact self_cost (stake := stake) ran

/-- Given a reachable claim, when the claimant refutes its own claim with an
earlier rotation, then it ends worse off than advancing by that rotation with
no claim open by exactly the treasury amount. -/
theorem earlier_self_refutation_costs (reach : Reachable p e (.claimed l c))
    (ok : stepFn p e (.refuteEarlier r c.suspender) t (.claimed l c) = some (f, next)) :
    ∃ plain out,
      stepFn p e (.accepted (.base (.rotate r.sn .keep c.suspender))) t
        (.ordinary (.present l)) = some (plain, out) ∧
      f.receivedBy c.suspender = plain.receivedBy c.suspender + (p.stake - p.treasuryAmount) ∧
      plain.receivedBy c.suspender + c.stake = f.receivedBy c.suspender + p.treasuryAmount ∧
      0 < p.treasuryAmount := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.2.1
  obtain ⟨live, claim, eq, after, _, _, _, joint, rfl, _⟩ := refuteEarlier_iff.mp ok
  cases eq
  have ran : Checkpoint.stepFn p.base (e.snapshot t) (.rotate r.sn .keep c.suspender) t
      (.present l) = some ({ hunter := p.base.premium l c.suspender },
        .present (l.rotated p.base r.sn)) := by
    have read : (e.snapshot t).rotationTo l.epoch l.sn r.sn = true := by
      simp only [SEnv.jointBy, Bool.and_eq_true] at joint; exact joint.2
    simp [keep_result, read, after]
  exact self_cost (stake := stake) ran

/-- Given a suspension action, including the new one, when it succeeds, then
the checkpoint stays live and neither the deposit nor its refund destination
changes. -/
theorem suspension_is_not_conviction
    (kind : match a with | .accepted (.base _) => False | _ => True)
    (ok : stepFn p e a t s = some (f, next)) :
    ∃ old new, s.checkpoint = .present old ∧ next.checkpoint = .present new ∧
      old.refundTo = new.refundTo ∧ f.base.dregIn = 0 ∧ f.base.convictor = none ∧
      f.base.refund = none ∧ Payment?.dreg f.base.hunter = 0 := by
  cases a with
  | accepted act =>
    rw [accepted_step_unchanged] at ok
    refine Suspension.suspension_is_not_conviction ?_ ok
    cases act <;> simp_all
  | refuteEarlier rotation payee =>
    obtain ⟨live, claim, rfl, _, _, _, _, _, rfl, rfl⟩ := refuteEarlier_iff.mp ok
    refine ⟨live, _, rfl, rfl, rfl, rfl, rfl, rfl, ?_⟩
    by_cases paid : p.base.P ≤ live.pool <;> simp [Params.premium, paid, Payment?.dreg]

/-! ## 3d. What the rule leaves open -/

/-- Given a successful earlier refutation, when the same rotation is submitted
to the same checkpoint with no claim open, then the ordinary advance accepts it
with the same successor and the same premium. The new action can use such a rotation
to close a claim; it moves the checkpoint no further than an advance already can. -/
theorem earlier_refutation_is_an_ordinary_advance
    (ok : stepFn p e (.refuteEarlier r who) t (.claimed l c) = some (f, next)) :
    stepFn p e (.accepted (.base (.rotate r.sn .keep who))) t (.ordinary (.present l)) =
      some ({ base := f.base }, next) := by
  obtain ⟨live, claim, eq, after, _, _, _, joint, rfl, rfl⟩ := refuteEarlier_iff.mp ok
  cases eq
  have read : (e.snapshot t).rotationTo l.epoch l.sn r.sn = true := by
    simp only [SEnv.jointBy, Bool.and_eq_true] at joint; exact joint.2
  simp [accepted_step_unchanged, Suspension.stepFn, keep_result, read, after]

/-- Given a successful earlier refutation, then the earlier rotation had its
joint receipts. A rotation without them refutes nothing. -/
theorem earlier_refutation_needs_joint_receipts
    (ok : stepFn p e (.refuteEarlier r who) t (.claimed l c) = some (f, next)) :
    e.jointBy t l r = true := by
  obtain ⟨live, claim, eq, _, _, _, _, joint, _⟩ := refuteEarlier_iff.mp ok
  cases eq
  exact joint

#print axioms duplicity_needs_one_sequence_number
#print axioms different_sequence_numbers_are_not_duplicity
#print axioms conviction_accepts_only_the_tips_sequence_number
#print axioms conviction_refuses_another_sequence_number
#print axioms chain_side_claim_iff
#print axioms refuteEarlier_iff
#print axioms accepted_step_unchanged
#print axioms accepted_reachable
#print axioms replay_cons_iff
#print axioms single_log_refuses_earlier_refutation
#print axioms refuteEarlier_refuses_outside_the_interval
#print axioms open_claim_backed
#print axioms suspended_backed
#print axioms stake_iff_claim
#print axioms refuter_wins
#print axioms earlier_refuter_wins
#print axioms refuted_claim_never_settles
#print axioms suspension_from_ordinary_needs_a_new_claim
#print axioms suspension_only_by_settlement
#print axioms late_receipts_lift
#print axioms value_conserved
#print axioms stake_never_lost_silently
#print axioms refuted_stake_split
#print axioms self_refutation_costs
#print axioms earlier_self_refutation_costs
#print axioms suspension_is_not_conviction
#print axioms earlier_refutation_is_an_ordinary_advance
#print axioms earlier_refutation_needs_joint_receipts

end CardanoKeri.Checkpoint.EarlierRefutation
