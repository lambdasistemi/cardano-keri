import CardanoKeri.CheckpointGoals
import CardanoKeri.CheckpointEventHistory

/-! # Checkpoint suspension guarantees (#734)

Each equivalence specifies acceptance in both directions. Fix the given
inputs, submit the named spend and compare the entire flow and successor.
The local Step in the base cases includes all of Checkpoint's guards.
Histories start at `keyUnknown` unless the statement supplies a prefix explicitly.

The claim is checked as a script can check it. A rotation earlier than the
claimed one, jointly confirmed, is the second way out of a claim on a later
rotation; concrete stories of it are in
`CardanoKeri.CheckpointSuspensionWitnesses`.
-/
namespace CardanoKeri.Checkpoint.Suspension
open Checkpoint Duplicity

variable {p : SParams} {e : SEnv} {t u : Slot} {l : Live} {c : Claim}
  {s next : SState} {f : SFlow} {r : Rotation} {who : Addr} {a : SAction}

private theorem keep_result {env : Env} {target : Seq} :
    Checkpoint.stepFn p.base env (.rotate target .keep who) t (.checkpointLive l) =
      if env.rotationTo l.epoch l.sn target = true ∧ l.sn < target then
        some ({ hunter := p.base.premium l who }, .checkpointLive (l.rotated p.base target))
      else none := by
  by_cases paid : p.base.P ≤ l.pool <;>
    simp [Checkpoint.stepFn, Env.bondOpOk, Live.rotated, Params.premium, paid]

private theorem maintain_iff {act : Action} {wrap : Live → SState} :
    maintain p e t l act wrap = some (f, next) ↔
      ∃ flow out, Step p.base (e.snapshot t) act t (.checkpointLive l) flow (.checkpointLive out) ∧
        f = { base := flow } ∧ next = wrap out := by
  simp only [maintain, T7_step_iff_stepFn]
  cases Checkpoint.stepFn p.base (e.snapshot t) act t (.checkpointLive l) with
  | none => simp
  | some pair =>
    rcases pair with ⟨flow, st⟩
    cases st <;> simp [and_assoc] <;> grind

namespace Inv

/-- Given any base state, when a base action is submitted, then precisely
the existing Step at this slot runs and no stake moves. -/
theorem base_iff {st : State} {act : Action} :
    stepFn p e (.base act) t (.base st) = some (f, next) ↔
      ∃ flow out, Step p.base (e.snapshot t) act t st flow out ∧
        f = { base := flow } ∧ next = .base out := by
  simp [stepFn, Option.map_eq_some_iff, T7_step_iff_stepFn] <;> grind

/-- Given any state, when a party claims, then the live output must still
hold B and a later rotation must open the commitment and be signed. Whether it
is the first establishment event after the tip is not a condition. There is no
pool, receipt or controller participation condition (R11–R18). -/
theorem suspend_iff :
    stepFn p e (.suspend r who) t s = some (f, next) ↔
      ∃ live, s = .base (.checkpointLive live) ∧ live.frozen = false ∧ live.sn < r.sn ∧
        e.opensNext live.epoch live.sn r = true ∧
        e.signed r = true ∧ f = { stakeIn := p.stake } ∧
        next = .checkpointClaimed live ⟨who, r, t, p.stake⟩ := by
  cases s with
  | base st =>
    cases st <;> simp [stepFn, SEnv.committedRotation, and_assoc] <;> grind
  | _ => simp [stepFn]

/-- Given a claim, when a base action is presented, then a rotation must
cover that event and splits the stake, and a duplicity conviction runs as it
would with no claim and returns the stake to the suspender. Poison and top-up
retain the claim. Freeze cannot spend the reserved B (R12, R17, R18). -/
theorem claimed_base_iff {act : Action} :
    stepFn p e (.base act) t (.checkpointClaimed l c) = some (f, next) ↔
      ∃ flow out, Step p.base (e.snapshot t) act t (.checkpointLive l) flow out ∧
        match act with
        | .rotate target _ payee =>
            target = c.rotation.sn ∧ e.names l c.rotation = true ∧
            f = ⟨flow, 0, some (payee, c.stake - p.treasuryAmount), p.treasuryAmount⟩ ∧ next = .base out
        | .topUp _ | .poison =>
            ∃ live, out = .checkpointLive live ∧ f = { base := flow } ∧ next = .checkpointClaimed live c
        | .convict .. =>
            f = { base := flow, stakeOut := some (c.suspender, c.stake) } ∧ next = .base out
        | _ => False := by
  cases act with
  | topUp | poison =>
    refine maintain_iff.trans ⟨?_, ?_⟩
    · rintro ⟨flow, out, step, hf, hn⟩
      exact ⟨flow, .checkpointLive out, step, out, rfl, hf, hn⟩
    · rintro ⟨flow, _, step, out, rfl, hf, hn⟩
      exact ⟨flow, out, step, hf, hn⟩
  | rotate target op payee =>
    simp only [stepFn, advance, refutation, T7_step_iff_stepFn]
    cases h : Checkpoint.stepFn p.base (e.snapshot t) (.rotate target op payee) t (.checkpointLive l) with
    | none => simp [guard]
    | some pair =>
      rcases pair with ⟨flow, out⟩
      have step := (T7_step_iff_stepFn _ _).mpr h
      cases step <;> simp [guard, and_assoc] <;> split <;> simp [failure] <;> grind
  | convict => simp [stepFn, Option.map_eq_some_iff, T7_step_iff_stepFn] <;> grind
  | _ => simp [stepFn]

/-- Given any state, when receipts are presented to refute, then only the
claimed event can advance, paying the usual premium if funded, donating the
treasury amount and paying the refuter the rest of the stake, at any time
before settlement (R12–R15). -/
theorem refute_iff :
    stepFn p e (.refute r who) t s = some (f, next) ↔
      ∃ live claim, s = .checkpointClaimed live claim ∧ r = claim.rotation ∧ live.sn < r.sn ∧
        e.jointBy t live r = true ∧
        f = { base := { hunter := p.base.premium live who }, stakeOut := some (who, claim.stake - p.treasuryAmount),
              donation := p.treasuryAmount } ∧
        next = .base (.checkpointLive (live.rotated p.base r.sn)) := by
  cases s with
  | checkpointClaimed live claim =>
    by_cases hr : r = claim.rotation
    · subst r
      simp [stepFn, advance, refutation, guard, keep_result, SEnv.jointBy]
      split <;> simp [failure] <;> (try split) <;> grind
    · simp [stepFn, hr, and_assoc]
  | _ => simp [stepFn]

/-- Given any state, when settlement is submitted, then exactly a still
open, mature claim pays B plus the stake and retains the tip (R16–R19). -/
theorem settle_iff :
    stepFn p e .settle t s = some (f, next) ↔
      ∃ live claim, s = .checkpointClaimed live claim ∧ claim.openedAt + p.window ≤ t ∧
        f = { base := { hunter := some { addr := claim.suspender, b := p.base.B } },
              stakeOut := some (claim.suspender, claim.stake) } ∧
        next = .checkpointSuspended live claim.rotation := by
  cases s <;> simp [stepFn, eq_comm, and_assoc]

/-- Given a settled suspension, when a base spend succeeds, then it is
ordinary maintenance preserving suspension or a separate duplicity conviction
with no B left to refund. Neither rotation nor freeze bypasses lift (R15–R17). -/
theorem suspended_base_iff {act : Action} :
    stepFn p e (.base act) t (.checkpointSuspended l r) = some (f, next) ↔
      match act with
      | .topUp _ | .poison =>
          ∃ flow out, Step p.base (e.snapshot t) act t (.checkpointLive l) flow (.checkpointLive out) ∧
            f = { base := flow } ∧ next = .checkpointSuspended out r
      | .convict .. =>
          ∃ flow out, Step p.base (e.snapshot t) act t (.checkpointLive { l with frozen := true }) flow out ∧
            f = { base := flow } ∧ next = .base out
      | _ => False := by
  cases act with
  | topUp | poison => exact maintain_iff
  | convict => simp [stepFn, Option.map_eq_some_iff, T7_step_iff_stepFn] <;> grind
  | _ => simp [stepFn]

/-- Given any state, when anyone lifts, then receipts for exactly the
settled rotation and a fresh B buy the ordinary advance. The claimant's
payout stays paid and no successor deposit signature is needed (R15–R17). -/
theorem lift_iff :
    stepFn p e (.lift r who) t s = some (f, next) ↔
      ∃ live, s = .checkpointSuspended live r ∧ live.sn < r.sn ∧ e.jointBy t live r = true ∧
        f = { base := { bIn := p.base.B, hunter := p.base.premium live who } } ∧
        next = .base (.checkpointLive (live.rotated p.base r.sn)) := by
  cases s with
  | checkpointSuspended live rot =>
    simp [stepFn, guard, keep_result, SEnv.jointBy]
    split <;> simp [failure] <;> (try split) <;> grind
  | _ => simp [stepFn]

/-- Given any state, when a rotation is presented as an earlier refutation,
then exactly an open claim, a rotation strictly between the tip and the
claimed one that opens the committed next keys, is signed and is jointly
confirmed advances the checkpoint and splits the stake as a refutation does. -/
theorem refuteEarlier_iff :
    stepFn p e (.refuteEarlier r who) t s = some (f, next) ↔
      ∃ live claim, s = .checkpointClaimed live claim ∧ live.sn < r.sn ∧ r.sn < claim.rotation.sn ∧
        e.opensNext live.epoch live.sn r = true ∧ e.signed r = true ∧ e.jointBy t live r = true ∧
        f = { base := { hunter := p.base.premium live who },
              stakeOut := some (who, claim.stake - p.treasuryAmount),
              donation := p.treasuryAmount } ∧
        next = .base (.checkpointLive (live.rotated p.base r.sn)) := by
  cases s with
  | checkpointClaimed live claim =>
    simp [stepFn, refuteEarlier, refutation, guard, keep_result, SEnv.jointBy]
    split <;> simp [failure] <;> (try split) <;> grind
  | _ => simp [stepFn]

/-- Given a trace prefix, when another spend precedes a suffix, then time
is ordered, that spend succeeds and replay continues at its output. -/
theorem replay_cons_iff {rest : History} :
    replay p e t s ((u, a) :: rest) = some next ↔
      t ≤ u ∧ ∃ flow out,
        stepFn p e a u s = some (flow, out) ∧ replay p e u out rest = some next := by
  simp only [replay]
  by_cases time : t ≤ u <;> simp [guard, time, Option.bind_eq_some_iff]

end Inv

/-- Given an event, when joint evidence is read, then both the attested
spend and that digest's receipts by the slot are necessary and sufficient. -/
theorem jointBy_iff :
    e.jointBy t l r = true ↔ e.env.rotationTo l.epoch l.sn r.sn = true ∧
      ∃ first, e.confirmation l.epoch l.sn r.sn = some (r.digest, first) ∧ first ≤ t := by
  have snap : (e.snapshot t).rotationTo l.epoch l.sn r.sn =
      (e.available t l.epoch l.sn r.sn && e.env.rotationTo l.epoch l.sn r.sn) := by
    by_cases h : e.available t l.epoch l.sn r.sn = true <;>
      simp [Env.rotationTo, Attestation.AdvanceReads.attested, SEnv.snapshot, h]
  simp only [SEnv.jointBy, snap, SEnv.names, SEnv.available]
  cases e.confirmation l.epoch l.sn r.sn with
  | none => simp
  | some row =>
    rcases row with ⟨digest, first⟩
    simp [and_assoc, and_comm]

/-- Given joint evidence, when time advances, then it remains usable (R15). -/
theorem jointBy_monotone (joint : e.jointBy t l r = true) (later : t ≤ u) :
    e.jointBy u l r = true := by
  obtain ⟨mint, first, row, byTime⟩ := jointBy_iff.mp joint
  exact jointBy_iff.mpr ⟨mint, first, row, Nat.le_trans byTime later⟩

/- A lower bound tracks the installed position after a refutation. Setting
it to zero gives the ordinary invariant from registration. -/
private def backed (e : SEnv) (l : Live) (r : Rotation) : Prop :=
  l.frozen = false ∧ l.sn < r.sn ∧
  e.opensNext l.epoch l.sn r = true ∧ e.signed r = true

private def valid (p : SParams) (e : SEnv) (n : Seq) : SState → Prop
  | .base .keyUnknown => n = 0
  | .base (.checkpointLive live) => n ≤ live.sn
  | .base _ => True
  | .checkpointClaimed live claim => n ≤ live.sn ∧ backed e live claim.rotation ∧ claim.stake = p.stake
  | .checkpointSuspended live rot => n ≤ live.sn ∧ backed e live rot

private theorem valid_step {n : Seq} (v : valid p e n s)
    (ok : stepFn p e a t s = some (f, next)) :
    valid p e n next := by
  cases a with
  | refuteEarlier =>
    obtain ⟨live, claim, rfl, after, _, _, _, _, _, rfl⟩ := Inv.refuteEarlier_iff.mp ok
    exact Nat.le_trans v.1 (Nat.le_of_lt after)
  | suspend =>
    obtain ⟨live, rfl, hf, hs, h1, h2, _, rfl⟩ := Inv.suspend_iff.mp ok
    exact ⟨v, ⟨hf, hs, h1, h2⟩, rfl⟩
  | refute =>
    obtain ⟨live, claim, rfl, rfl, hs, _, _, rfl⟩ := Inv.refute_iff.mp ok
    exact Nat.le_trans v.1 (Nat.le_of_lt hs)
  | settle =>
    obtain ⟨live, claim, rfl, _, _, rfl⟩ := Inv.settle_iff.mp ok
    exact ⟨v.1, v.2.1⟩
  | lift =>
    obtain ⟨live, rfl, hs, _, _, rfl⟩ := Inv.lift_iff.mp ok
    exact Nat.le_trans v.1 (Nat.le_of_lt hs)
  | base act =>
    cases s with
    | base =>
      obtain ⟨flow, out, step, _, rfl⟩ := Inv.base_iff.mp ok
      cases step <;> simp [valid] at v ⊢ <;> omega'
    | checkpointClaimed live claim =>
      obtain ⟨flow, out, step, effects⟩ := Inv.claimed_base_iff.mp ok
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
    | checkpointSuspended live rot =>
      have effects := Inv.suspended_base_iff.mp ok
      cases act <;> simp only at effects <;> try contradiction
      all_goals
        obtain ⟨flow, out, step, _, rfl⟩ := effects
        cases step <;> first | exact v | trivial

private theorem valid_replay {n : Seq} {h : History} (v : valid p e n s)
    (done : replay p e t s h = some next) : valid p e n next := by
  induction h generalizing t s with
  | nil => simp [replay] at done; subst next; exact v
  | cons pair _ ih =>
    obtain ⟨_, _, _, step, tail⟩ := Inv.replay_cons_iff.mp done
    exact ih (valid_step v step) tail

private theorem valid_reachable (reach : Reachable p e s) : valid p e 0 s := by
  obtain ⟨_, done⟩ := reach
  exact valid_replay (s := .base .keyUnknown) rfl done

/-- Given a reachable claim, when the checkpoint is read, then it still
holds the creation stake and B against a later, committed, signed rotation
(R18–R19). -/
theorem open_claim_backed (reach : Reachable p e (.checkpointClaimed l c)) :
    l.frozen = false ∧ l.sn < c.rotation.sn ∧
    e.opensNext l.epoch l.sn c.rotation = true ∧
    e.signed c.rotation = true ∧ c.stake = p.stake ∧
    (SState.checkpointClaimed l c).stakeHeld = p.stake ∧ (SState.checkpointClaimed l c).bHeld p = p.base.B := by
  obtain ⟨_, ⟨hf, hs, h1, h2⟩, stake⟩ := valid_reachable reach
  exact ⟨hf, hs, h1, h2, stake, stake, by simp [SState.bHeld, SState.withoutClaim,
    State.bHeld, Live.bHeld, hf]⟩

/-- Given a reachable suspension, when its output is read, then the event
is later, committed and signed, B and stake have left, and the original deposit
remains (R17). -/
theorem suspended_backed (reach : Reachable p e (.checkpointSuspended l r)) :
    l.frozen = false ∧ l.sn < r.sn ∧
    e.opensNext l.epoch l.sn r = true ∧ e.signed r = true ∧
    (SState.checkpointSuspended l r).stakeHeld = 0 ∧ (SState.checkpointSuspended l r).bHeld p = 0 ∧
    (SState.checkpointSuspended l r).held p = p.base.D + l.pool := by
  obtain ⟨_, hf, hs, h1, h2⟩ := valid_reachable reach
  exact ⟨hf, hs, h1, h2, rfl, rfl, by simp [SState.held, SState.withoutClaim,
    SState.stakeHeld, SState.bHeld, State.poolHeld, State.dregHeld]⟩

/-- Given any reachable output, when inspecting its stake, then only an
open claim holds it (R18). -/
theorem stake_iff_claim (reach : Reachable p e s) :
    (0 < s.stakeHeld ↔ ∃ live claim, s = .checkpointClaimed live claim) ∧
      (s.stakeHeld = 0 ∨ s.stakeHeld = p.stake) := by
  cases s with
  | checkpointClaimed live claim =>
    have stake := (valid_reachable reach).2.2
    simp [SState.stakeHeld, stake, Nat.lt_of_lt_of_le p.htreasury p.hcovered]
  | _ => simp [SState.stakeHeld]

/-- Given the claimed event's receipts, when any party submits them before
settlement, even after maturity, then it advances and takes what the treasury does not (R19). -/
theorem refuter_wins (reach : Reachable p e (.checkpointClaimed l c))
    (joint : e.jointBy t l c.rotation = true) (payee : Addr) :
    stepFn p e (.refute c.rotation payee) t (.checkpointClaimed l c) =
      some ({ base := { hunter := p.base.premium l payee }, stakeOut := some (payee, p.stake - p.treasuryAmount),
              donation := p.treasuryAmount },
            .base (.checkpointLive (l.rotated p.base c.rotation.sn))) := by
  obtain ⟨_, h, stake⟩ := valid_reachable reach
  exact Inv.refute_iff.mpr ⟨l, c, rfl, rfl, h.2.1, joint, by rw [stake], rfl⟩

/-- Given an earlier rotation inside the interval, committed, signed and
jointly confirmed, when anyone submits it before settlement, even after
maturity, then it refutes the claim and takes what the treasury does not. -/
theorem earlier_refuter_wins (reach : Reachable p e (.checkpointClaimed l c))
    (after : l.sn < r.sn) (before : r.sn < c.rotation.sn)
    (opens : e.opensNext l.epoch l.sn r = true) (signs : e.signed r = true)
    (joint : e.jointBy t l r = true) (payee : Addr) :
    stepFn p e (.refuteEarlier r payee) t (.checkpointClaimed l c) =
      some ({ base := { hunter := p.base.premium l payee },
              stakeOut := some (payee, p.stake - p.treasuryAmount),
              donation := p.treasuryAmount },
            .base (.checkpointLive (l.rotated p.base r.sn))) := by
  have stake := (valid_reachable reach).2.2
  exact Inv.refuteEarlier_iff.mpr
    ⟨l, c, rfl, after, before, opens, signs, joint, by rw [stake], rfl⟩

/-- Given a claim, when the first rotation of an advance succeeds, then
it refutes this very rotation and splits the stake with the rotator (R12, R19). -/
theorem advance_refutes {target : Seq} {op : BondOp}
    (ok : stepFn p e (.base (.rotate target op who)) t (.checkpointClaimed l c) = some (f, next)) :
    target = c.rotation.sn ∧ e.jointBy t l c.rotation = true ∧
    f.stakeOut = some (who, c.stake - p.treasuryAmount) ∧ f.donation = p.treasuryAmount ∧
    next.withoutClaim.sn? = some target ∧ next.stakeHeld = 0 := by
  obtain ⟨flow, out, step, rfl, name, rfl, rfl⟩ := Inv.claimed_base_iff.mp ok
  cases step <;> simp_all [SEnv.jointBy, SState.withoutClaim, State.sn?, SState.stakeHeld]

/-- Given a claim, when it is resolved by a refutation of the claimed rotation
or an advance to it, then no later history can settle it, even after another
claim (R19). The earlier refutation is not one of those two: after it the
claimed rotation can be claimed again, with a new stake
(`Witnesses.earlier_refuted_rotation_can_be_claimed_again`). -/
theorem refuted_claim_never_settles {rest : History} {out : SState}
    (how : a = .refute c.rotation who ∨ ∃ op, a = .base (.rotate c.rotation.sn op who))
    (ok : stepFn p e a t (.checkpointClaimed l c) = some (f, next))
    (later : replay p e t next rest = some out) :
    (∀ live, out ≠ .checkpointSuspended live c.rotation) ∧
    (∀ live claim, out = .checkpointClaimed live claim → c.rotation.sn < claim.rotation.sn) := by
  have start : valid p e c.rotation.sn next := by
    rcases how with rfl | ⟨op, rfl⟩
    · obtain ⟨live, claim, eq, _, _, _, _, rfl⟩ := Inv.refute_iff.mp ok
      exact Nat.le_refl _
    · obtain ⟨flow, live, step, _, _, _, rfl⟩ := Inv.claimed_base_iff.mp ok
      cases step <;> exact Nat.le_refl _
  have bound := valid_replay start later
  constructor
  · intro live eq
    subst out
    exact Nat.not_lt_of_ge bound.1 bound.2.2.1
  · intro live claim eq
    subst out
    exact Nat.lt_of_le_of_lt bound.1 bound.2.1.2.1

/-- Given a still open claim, when the first eligible slot arrives or
passes, then settlement can pay even if nobody submitted available receipts. -/
theorem settlement_enabled (mature : c.openedAt + p.window ≤ t) :
    stepFn p e .settle t (.checkpointClaimed l c) =
      some ({ base := { hunter := some { addr := c.suspender, b := p.base.B } },
              stakeOut := some (c.suspender, c.stake) }, .checkpointSuspended l c.rotation) := by
  exact Inv.settle_iff.mpr ⟨l, c, rfl, mature, rfl, rfl⟩

private theorem enters_suspension
    (ok : stepFn p e a t s = some (f, .checkpointSuspended l r)) :
    (∃ live, s = .checkpointSuspended live r) ∨
    (∃ claim, s = .checkpointClaimed l claim ∧ a = .settle ∧ claim.rotation = r ∧
      claim.openedAt + p.window ≤ t) := by
  cases a with
  | refuteEarlier =>
    obtain ⟨_, _, _, _, _, _, _, _, _, eq⟩ := Inv.refuteEarlier_iff.mp ok
    cases eq
  | settle =>
    obtain ⟨live, claim, rfl, time, _, eq⟩ := Inv.settle_iff.mp ok
    cases eq
    exact .inr ⟨claim, rfl, rfl, rfl, time⟩
  | suspend => simp [Inv.suspend_iff] at ok
  | refute => simp [Inv.refute_iff] at ok
  | lift => simp [Inv.lift_iff] at ok
  | base act =>
    cases s with
    | base => simp [Inv.base_iff] at ok
    | checkpointClaimed =>
      obtain ⟨_, _, _, effect⟩ := Inv.claimed_base_iff.mp ok
      cases act <;> simp at effect
    | checkpointSuspended =>
      have effect := Inv.suspended_base_iff.mp ok
      cases act <;> simp at effect <;> grind

private theorem settlement_prefix {h : History}
    (done : replay p e t s h = some (.checkpointSuspended l r)) :
    (∃ live, s = .checkpointSuspended live r) ∨
    ∃ before after slot live claim,
      h = before ++ (slot, SAction.settle) :: after ∧
      replay p e t s before = some (.checkpointClaimed live claim) ∧
      claim.rotation = r ∧ claim.openedAt + p.window ≤ slot ∧
      replay p e slot (.checkpointSuspended live r) after = some (.checkpointSuspended l r) := by
  induction h generalizing t s with
  | nil =>
    simp [replay] at done
    exact .inl ⟨l, done⟩
  | cons pair rest ih =>
    obtain ⟨u, act⟩ := pair
    obtain ⟨time, flow, out, step, tail⟩ := Inv.replay_cons_iff.mp done
    rcases ih tail with ⟨live, rfl⟩ | ⟨before, after, slot, live, claim, rfl, pre, named, age, post⟩
    · rcases enters_suspension step with prior | ⟨claim, rfl, rfl, named, age⟩
      · exact .inl prior
      · exact .inr ⟨[], rest, u, live, claim, rfl, rfl, named, age, tail⟩
    · exact .inr ⟨(u, act) :: before, after, slot, live, claim, rfl,
        Inv.replay_cons_iff.mpr ⟨time, flow, out, step, pre⟩, named, age, post⟩

/-- Given an ordered history from registration, when suspension is observed,
then a real claim matured and settled on that history. Maintenance can follow. -/
theorem suspension_only_by_settlement {h : History}
    (done : replay p e 0 (.base .keyUnknown) h = some (.checkpointSuspended l r)) :
    ∃ before after slot live claim,
      h = before ++ (slot, SAction.settle) :: after ∧
      replay p e 0 (.base .keyUnknown) before = some (.checkpointClaimed live claim) ∧
      claim.rotation = r ∧ claim.openedAt + p.window ≤ slot ∧
      replay p e slot (.checkpointSuspended live r) after = some (.checkpointSuspended l r) := by
  exact (settlement_prefix done).resolve_left (by simp)

/-- From a base state a successful step stays one or opens a claim. -/
private theorem base_successor {st : State}
    (ok : stepFn p e a t (.base st) = some (f, next)) :
    (∃ st', next = .base st') ∨
      ∃ rot who, a = .suspend rot who ∧ ∃ live claim, next = .checkpointClaimed live claim := by
  cases a with
  | suspend rot who =>
    obtain ⟨live, _, _, _, _, _, _, rfl⟩ := Inv.suspend_iff.mp ok
    exact .inr ⟨rot, who, rfl, _, _, rfl⟩
  | base act =>
    obtain ⟨_, out, _, _, rfl⟩ := Inv.base_iff.mp ok
    exact .inl ⟨out, rfl⟩
  | refuteEarlier => simp [Inv.refuteEarlier_iff] at ok
  | refute => simp [Inv.refute_iff] at ok
  | settle => simp [Inv.settle_iff] at ok
  | lift => simp [Inv.lift_iff] at ok

/-- From a claim a successful step is the settlement, or leaves a claim or an
base state. -/
private theorem claimed_successor (ok : stepFn p e a t (.checkpointClaimed l c) = some (f, next)) :
    a = .settle ∨ (∃ live, next = .checkpointClaimed live c) ∨ ∃ st, next = .base st := by
  cases a with
  | settle => exact .inl rfl
  | suspend => simp [Inv.suspend_iff] at ok
  | lift => simp [Inv.lift_iff] at ok
  | refuteEarlier =>
    obtain ⟨_, _, _, _, _, _, _, _, _, rfl⟩ := Inv.refuteEarlier_iff.mp ok
    exact .inr (.inr ⟨_, rfl⟩)
  | refute =>
    obtain ⟨_, _, _, _, _, _, _, rfl⟩ := Inv.refute_iff.mp ok
    exact .inr (.inr ⟨_, rfl⟩)
  | base act =>
    obtain ⟨_, out, _, effects⟩ := Inv.claimed_base_iff.mp ok
    cases act with
    | rotate => exact .inr (.inr ⟨_, effects.2.2.2⟩)
    | topUp | poison =>
      obtain ⟨live, _, _, rfl⟩ := effects
      exact .inr (.inl ⟨live, rfl⟩)
    | convict => exact .inr (.inr ⟨_, effects.2⟩)
    | register | freeze => exact effects.elim

/-- Given a checkpoint in a base state, when a later history reaches a suspension,
then someone opened a new claim, with a new stake, and settled it. -/
theorem suspension_from_base_needs_a_new_claim {st : State} {h : History}
    (done : replay p e t (.base st) h = some (.checkpointSuspended l r)) :
    (∃ slot rotation suspender, (slot, SAction.suspend rotation suspender) ∈ h) ∧
      ∃ slot, (slot, SAction.settle) ∈ h := by
  have key : ∀ (h : History) (t : Slot) (s : SState),
      replay p e t s h = some (.checkpointSuspended l r) →
      match s with
      | .base _ =>
          (∃ slot rotation suspender, (slot, SAction.suspend rotation suspender) ∈ h) ∧
            ∃ slot, (slot, SAction.settle) ∈ h
      | .checkpointClaimed .. => ∃ slot, (slot, SAction.settle) ∈ h
      | .checkpointSuspended .. => True := by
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
      obtain ⟨_, flow, out, step, tail⟩ := Inv.replay_cons_iff.mp done
      have next := ih u out tail
      cases s with
      | checkpointSuspended => trivial
      | base st =>
        rcases base_successor step with ⟨st', rfl⟩ | ⟨rot, who, rfl, live, claim, rfl⟩
        · obtain ⟨⟨slot, rot, who, claimed⟩, slot', settled⟩ := next
          exact ⟨⟨slot, rot, who, List.mem_cons_of_mem _ claimed⟩,
            slot', List.mem_cons_of_mem _ settled⟩
        · obtain ⟨slot, settled⟩ := next
          exact ⟨⟨u, rot, who, List.mem_cons_self⟩, slot, List.mem_cons_of_mem _ settled⟩
      | checkpointClaimed live claim =>
        rcases claimed_successor step with rfl | ⟨live', rfl⟩ | ⟨st', rfl⟩
        · exact ⟨u, List.mem_cons_self⟩
        · obtain ⟨slot, settled⟩ := next
          exact ⟨slot, List.mem_cons_of_mem _ settled⟩
        · obtain ⟨_, slot, settled⟩ := next
          exact ⟨slot, List.mem_cons_of_mem _ settled⟩
  exact key h t (.base st) done

/-- Given a suspension, when anyone brings the late receipts, then the
checkpoint follows the rotation, with B restored and no second payout. -/
theorem late_receipts_lift (reach : Reachable p e (.checkpointSuspended l r))
    (joint : e.jointBy t l r = true) (payee : Addr) :
    stepFn p e (.lift r payee) t (.checkpointSuspended l r) =
      some ({ base := { bIn := p.base.B, hunter := p.base.premium l payee } },
            .base (.checkpointLive (l.rotated p.base r.sn))) := by
  exact Inv.lift_iff.mpr ⟨l, rfl, (valid_reachable reach).2.2.1, joint, rfl, rfl⟩

/-- Given any output, when consumers read, then the ordinary gates still
apply. A claim blocks keys immediately and settlement blocks both uses. -/
theorem consumers_iff (params : SParams) (now : Slot) (st : SState) :
    (consumableKeys params now st = true ↔
      ∃ base, st = .base base ∧ consumableState params.base now base) ∧
    (consumableAnchors params now st = true ↔
      consumableState params.base now st.withoutClaim ∧
      ¬ ∃ live rot, st = .checkpointSuspended live rot) := by
  cases st <;> simp [consumableKeys, consumableAnchors, SState.withoutClaim, consumableStateB_iff]

private theorem base_value {env : Env} {act : Action} {st out : State} {flow : Flow}
    (step : Step p.base env act t st flow out) :
    (SState.base st).held p + ({ base := flow } : SFlow).funded =
      (SState.base out).held p + ({ base := flow } : SFlow).paid := by
  obtain ⟨dep, bond, pool⟩ := T6_component_conservation _ _ step
  simp [SState.held, SState.withoutClaim, SState.bHeld, SState.stakeHeld,
    SFlow.paid, SFlow.funded, paymentValue]
  omega'

local macro "balance_step" : tactic =>
  `(tactic| (simp [SState.held, SState.withoutClaim, SState.stakeHeld, SState.bHeld,
    SFlow.funded, SFlow.paid, paymentValue, Payment?.dreg, Payment?.b, Payment?.pool,
    State.dregHeld, State.bHeld, State.poolHeld, Live.bHeld, Live.rotated, Params.premium] <;>
    (try simp_all [Payment?.dreg, Payment?.b, Payment?.pool]) <;> omega'))

/-- Given a reachable spend, when it succeeds, then all locked and paid
value balances, including any premium, B, deposit, stake and pool (R17–R18). -/
theorem value_conserved (reach : Reachable p e s)
    (ok : stepFn p e a t s = some (f, next)) :
    s.held p + f.funded = next.held p + f.paid := by
  cases a with
  | refuteEarlier =>
    obtain ⟨live, claim, rfl, _, _, _, _, _, rfl, rfl⟩ := Inv.refuteEarlier_iff.mp ok
    have unfrozen := (open_claim_backed reach).1
    have stake := (open_claim_backed reach).2.2.2.2.1
    have covered := p.hcovered
    by_cases paid : p.base.P ≤ live.pool <;>
      simp only [Live.rotated, Params.premium, paid, ↓reduceIte] <;> balance_step
  | suspend =>
    obtain ⟨live, rfl, _, _, _, _, rfl, rfl⟩ := Inv.suspend_iff.mp ok
    balance_step
  | settle =>
    obtain ⟨live, claim, rfl, _, rfl, rfl⟩ := Inv.settle_iff.mp ok
    have unfrozen := (open_claim_backed reach).1
    balance_step
  | refute =>
    obtain ⟨live, claim, rfl, _, _, _, rfl, rfl⟩ := Inv.refute_iff.mp ok
    have stake := (open_claim_backed reach).2.2.2.2.1
    have covered := p.hcovered
    by_cases paid : p.base.P ≤ live.pool <;>
      simp only [Live.rotated, Params.premium, paid, ↓reduceIte] <;> balance_step
  | lift =>
    obtain ⟨live, rfl, _, _, rfl, rfl⟩ := Inv.lift_iff.mp ok
    have unfrozen := (suspended_backed reach).1
    by_cases paid : p.base.P ≤ live.pool <;>
      simp only [Live.rotated, Params.premium, paid, ↓reduceIte] <;> balance_step
  | base act =>
    cases s with
    | base =>
      obtain ⟨flow, out, step, rfl, rfl⟩ := Inv.base_iff.mp ok
      exact base_value step
    | checkpointClaimed live claim =>
      have unfrozen := (open_claim_backed reach).1
      have stake := (open_claim_backed reach).2.2.2.2.1
      have covered := p.hcovered
      obtain ⟨flow, out, step, effects⟩ := Inv.claimed_base_iff.mp ok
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
    | checkpointSuspended =>
      have effects := Inv.suspended_base_iff.mp ok
      cases act <;> simp only at effects <;> try contradiction
      all_goals
        obtain ⟨flow, out, step, rfl, rfl⟩ := effects
        cases step <;> balance_step

/-- Given a claim, when a duplicity conviction is presented, then it is
accepted exactly when the same live checkpoint accepts it with no claim, pays
everything that conviction pays and the claim's stake to the suspender. Its
result is that conviction's result: no claim and no stake held. -/
theorem conviction_during_claim_returns_stake {commitment : Commitment} :
    stepFn p e (.base (.convict who commitment)) t (.checkpointClaimed l c) =
      (stepFn p e (.base (.convict who commitment)) t (.base (.checkpointLive l))).map
        (fun (flow, out) => ({ flow with stakeOut := some (c.suspender, c.stake) }, out)) := by
  simp only [stepFn]
  cases Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t (.checkpointLive l) <;> rfl

/-- Given a checkpoint that accepts a duplicity conviction, when a claim is
open on it, then it still accepts that conviction. A claim shields nothing. -/
theorem claim_never_shields_duplicity {commitment : Commitment}
    (enabled : (stepFn p e (.base (.convict who commitment)) t
      (.base (.checkpointLive l))).isSome = true) :
    (stepFn p e (.base (.convict who commitment)) t (.checkpointClaimed l c)).isSome = true := by
  rw [conviction_during_claim_returns_stake, Option.isSome_map]
  exact enabled

/-- Given a reachable claim, when any spend of it succeeds, then either the
same claim stays and no stake moves, or the whole stake leaves in that spend:
split between a refuting or advancing party and the treasury, to the suspender
at settlement, or to the suspender at conviction. A refutation by an earlier
rotation splits it as the other two refutations do. -/
theorem stake_never_lost_silently (reach : Reachable p e (.checkpointClaimed l c))
    (ok : stepFn p e a t (.checkpointClaimed l c) = some (f, next)) :
    f.stakeIn = 0 ∧
    ((∃ live, next = .checkpointClaimed live c ∧ f.stakeOut = none ∧ f.donation = 0) ∨
     (next.stakeHeld = 0 ∧ c.stake = p.stake ∧
       ((∃ payee, (a = .refute c.rotation payee ∨
             (∃ op, a = .base (.rotate c.rotation.sn op payee)) ∨
             (∃ earlier : Rotation, earlier.sn < c.rotation.sn ∧
               a = .refuteEarlier earlier payee)) ∧
           f.donation = p.treasuryAmount ∧
           f.stakeOut = some (payee, c.stake - f.donation) ∧ c.stake - f.donation + f.donation = c.stake) ∨
        (a = .settle ∧ f.stakeOut = some (c.suspender, c.stake) ∧ f.donation = 0) ∨
        (∃ payee commitment, a = .base (.convict payee commitment) ∧
          f.stakeOut = some (c.suspender, c.stake) ∧ f.donation = 0)))) := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.1
  have covered := p.hcovered
  have split : c.stake - p.treasuryAmount + p.treasuryAmount = c.stake := by omega'
  cases a with
  | refuteEarlier rotation payee =>
    obtain ⟨_, _, eq, _, before, _, _, _, rfl, rfl⟩ := Inv.refuteEarlier_iff.mp ok
    cases eq
    exact ⟨rfl, .inr ⟨rfl, stake, .inl ⟨payee, .inr (.inr ⟨rotation, before, rfl⟩),
      rfl, rfl, split⟩⟩⟩
  | suspend => simp [Inv.suspend_iff] at ok
  | lift => simp [Inv.lift_iff] at ok
  | refute rotation payee =>
    obtain ⟨_, _, eq, named, _, _, rfl, rfl⟩ := Inv.refute_iff.mp ok
    cases eq
    subst named
    exact ⟨rfl, .inr ⟨rfl, stake, .inl ⟨payee, .inl rfl, rfl, rfl, split⟩⟩⟩
  | settle =>
    obtain ⟨_, _, eq, _, rfl, rfl⟩ := Inv.settle_iff.mp ok
    cases eq
    exact ⟨rfl, .inr ⟨rfl, stake, .inr (.inl ⟨rfl, rfl, rfl⟩)⟩⟩
  | base act =>
    obtain ⟨flow, out, _, effects⟩ := Inv.claimed_base_iff.mp ok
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
is more than nothing, is donated to the registry's treasury and the refuter
gets exactly the rest of the stake. -/
theorem refuted_stake_split (reach : Reachable p e (.checkpointClaimed l c))
    (how : a = .refute c.rotation who ∨ (∃ op, a = .base (.rotate c.rotation.sn op who)) ∨
      (∃ earlier : Rotation, a = .refuteEarlier earlier who))
    (ok : stepFn p e a t (.checkpointClaimed l c) = some (f, next)) :
    f.donation = p.treasuryAmount ∧ 0 < f.donation ∧
    f.stakeOut = some (who, p.stake - p.treasuryAmount) ∧
    p.stake - p.treasuryAmount + f.donation = p.stake ∧
    ∀ w : Singular.World, (f.donate w).treasury = w.treasury + p.treasuryAmount := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.1
  have covered := p.hcovered
  have positive := p.htreasury
  have paid : f.stakeOut = some (who, c.stake - p.treasuryAmount) ∧
      f.donation = p.treasuryAmount := by
    rcases how with rfl | ⟨op, rfl⟩ | ⟨earlier, rfl⟩
    · obtain ⟨_, _, eq, _, _, _, rfl, _⟩ := Inv.refute_iff.mp ok
      cases eq
      exact ⟨rfl, rfl⟩
    · have split := advance_refutes ok
      exact ⟨split.2.2.1, split.2.2.2.1⟩
    · obtain ⟨_, _, eq, _, _, _, _, _, rfl, _⟩ := Inv.refuteEarlier_iff.mp ok
      cases eq
      exact ⟨rfl, rfl⟩
  refine ⟨paid.2, by omega', by rw [paid.1, stake], by omega', fun w => ?_⟩
  simp only [SFlow.donate, paid.2]

/- What a claimant who splits its own stake receives, beside what the same
rotation pays it with no claim open. -/
private theorem self_cost {plain : Flow} {out : State} {target : Seq} {op : BondOp}
    (stake : c.stake = p.stake)
    (ran : Checkpoint.stepFn p.base (e.snapshot t) (.rotate target op c.suspender) t
      (.checkpointLive l) = some (plain, out)) :
    ∃ plain' out',
      stepFn p e (.base (.rotate target op c.suspender)) t
        (.base (.checkpointLive l)) = some (plain', out') ∧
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
  refine ⟨{ base := plain }, .base out, by simp [stepFn, ran], receipt,
    ?_, positive⟩
  rw [receipt]
  omega'

/-- Given a reachable claim, when the claimant refutes it or advances past it,
then everything that spend pays the claimant's address is what the same
rotation pays it with no claim open, plus the stake less the treasury amount.
Having locked the stake, it ends worse off than never claiming by exactly the
treasury amount. -/
theorem self_refutation_costs {op : BondOp} (reach : Reachable p e (.checkpointClaimed l c))
    (how : a = .refute c.rotation c.suspender ∧ op = .keep ∨
      a = .base (.rotate c.rotation.sn op c.suspender))
    (ok : stepFn p e a t (.checkpointClaimed l c) = some (f, next)) :
    ∃ plain out,
      stepFn p e (.base (.rotate c.rotation.sn op c.suspender)) t (.base (.checkpointLive l)) =
        some (plain, out) ∧
      f.receivedBy c.suspender = plain.receivedBy c.suspender + (p.stake - p.treasuryAmount) ∧
      plain.receivedBy c.suspender + c.stake =
        f.receivedBy c.suspender + p.treasuryAmount ∧
      0 < p.treasuryAmount := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.1
  have paid : ∃ plain out,
      Checkpoint.stepFn p.base (e.snapshot t) (.rotate c.rotation.sn op c.suspender) t
        (.checkpointLive l) = some (plain, out) ∧
      f = ⟨plain, 0, some (c.suspender, c.stake - p.treasuryAmount), p.treasuryAmount⟩ := by
    have spent : advance p e t l c c.rotation.sn op c.suspender = some (f, next) := by
      rcases how with ⟨rfl, rfl⟩ | rfl
      · simpa [stepFn] using ok
      · simpa [stepFn] using ok
    cases h : Checkpoint.stepFn p.base (e.snapshot t)
        (.rotate c.rotation.sn op c.suspender) t (.checkpointLive l) with
    | none => simp [advance, refutation, h, guard] at spent
    | some pair =>
      rcases pair with ⟨plain, out⟩
      refine ⟨plain, out, rfl, ?_⟩
      simp [advance, refutation, h, guard] at spent
      split at spent <;> simp [failure] at spent
      exact spent.1.symm
  obtain ⟨plain, out, ran, rfl⟩ := paid
  exact self_cost (stake := stake) ran

/-- Given a reachable claim, when the claimant refutes its own claim with an
earlier rotation, then it ends worse off than advancing by that rotation with
no claim open by exactly the treasury amount. -/
theorem earlier_self_refutation_costs (reach : Reachable p e (.checkpointClaimed l c))
    (ok : stepFn p e (.refuteEarlier r c.suspender) t (.checkpointClaimed l c) = some (f, next)) :
    ∃ plain out,
      stepFn p e (.base (.rotate r.sn .keep c.suspender)) t (.base (.checkpointLive l)) =
        some (plain, out) ∧
      f.receivedBy c.suspender = plain.receivedBy c.suspender + (p.stake - p.treasuryAmount) ∧
      plain.receivedBy c.suspender + c.stake =
        f.receivedBy c.suspender + p.treasuryAmount ∧
      0 < p.treasuryAmount := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.1
  obtain ⟨live, claim, eq, after, _, _, _, joint, rfl, _⟩ := Inv.refuteEarlier_iff.mp ok
  cases eq
  have ran : Checkpoint.stepFn p.base (e.snapshot t) (.rotate r.sn .keep c.suspender) t
      (.checkpointLive l) = some ({ hunter := p.base.premium l c.suspender },
        .checkpointLive (l.rotated p.base r.sn)) := by
    have read : (e.snapshot t).rotationTo l.epoch l.sn r.sn = true := by
      simp only [SEnv.jointBy, Bool.and_eq_true] at joint; exact joint.2
    simp [keep_result, read, after]
  exact self_cost (stake := stake) ran

/-- Given a suspension action, when it succeeds, then the checkpoint stays
live and neither the deposit nor its refund destination changes (R16–R17). -/
theorem suspension_is_not_conviction
    (kind : match a with | .base _ => False | _ => True)
    (ok : stepFn p e a t s = some (f, next)) :
    ∃ old new, s.withoutClaim = .checkpointLive old ∧ next.withoutClaim = .checkpointLive new ∧
      old.refundTo = new.refundTo ∧ f.base.dregIn = 0 ∧ f.base.convictor = none ∧
      f.base.refund = none ∧ Payment?.dreg f.base.hunter = 0 := by
  cases a with
  | base => contradiction
  | refuteEarlier =>
    obtain ⟨live, claim, rfl, _, _, _, _, _, rfl, rfl⟩ := Inv.refuteEarlier_iff.mp ok
    refine ⟨live, _, rfl, rfl, rfl, rfl, rfl, rfl, ?_⟩
    by_cases paid : p.base.P ≤ live.pool <;> simp [Params.premium, paid, Payment?.dreg]
  | suspend =>
    obtain ⟨live, rfl, _, _, _, _, rfl, rfl⟩ := Inv.suspend_iff.mp ok
    exact ⟨live, live, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  | settle =>
    obtain ⟨live, claim, rfl, _, rfl, rfl⟩ := Inv.settle_iff.mp ok
    exact ⟨live, live, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  | refute =>
    obtain ⟨live, claim, rfl, _, _, _, rfl, rfl⟩ := Inv.refute_iff.mp ok
    refine ⟨live, _, rfl, rfl, rfl, rfl, rfl, rfl, ?_⟩
    by_cases paid : p.base.P ≤ live.pool <;> simp [Params.premium, paid, Payment?.dreg]
  | lift =>
    obtain ⟨live, rfl, _, _, rfl, rfl⟩ := Inv.lift_iff.mp ok
    refine ⟨live, _, rfl, rfl, rfl, rfl, rfl, rfl, ?_⟩
    by_cases paid : p.base.P ≤ live.pool <;> simp [Params.premium, paid, Payment?.dreg]

/-! ## Two rotations at different sequence numbers are never duplicity

An earlier rotation and the claimed one are not a duplicity: a conviction needs
one sequence number, so the conviction path cannot do what the earlier
refutation does. -/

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
another sequence number, when anyone convicts it, from the base, the
claimed or the suspended state, then the spend is refused. -/
theorem conviction_refuses_another_sequence_number {commitment : Commitment}
    (other : ∀ comparison, e.env.comparison l.epoch l.sn = some comparison →
      comparison.rival.event.sn ≠ l.sn) :
    stepFn p e (.base (.convict who commitment)) t (.base (.checkpointLive l)) = none ∧
    stepFn p e (.base (.convict who commitment)) t (.checkpointClaimed l c) = none ∧
    stepFn p e (.base (.convict who commitment)) t (.checkpointSuspended l r) = none := by
  have no : e.env.acceptsRival l.epoch l.sn = false := by
    cases found : e.env.comparison l.epoch l.sn with
    | none => simp [Env.acceptsRival, found]
    | some comparison =>
      exact Bool.eq_false_iff.mpr fun h => other comparison found
        (conviction_accepts_only_the_tips_sequence_number h comparison found)
  have refused : ∀ live : Live, live.epoch = l.epoch → live.sn = l.sn →
      Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t (.checkpointLive live) = none := by
    intro live epoch sn
    have same : (e.snapshot t).acceptsRival live.epoch live.sn = false := by
      rw [epoch, sn]; exact no
    simp [Checkpoint.stepFn, same]
  simp [stepFn, refused l rfl rfl, refused { l with frozen := true } rfl rfl]

/-! ## The bounds and limits of the earlier refutation -/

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
    stepFn p e (.refuteEarlier r who) t (.checkpointClaimed l c) = none := by
  cases ran : stepFn p e (.refuteEarlier r who) t (.checkpointClaimed l c) with
  | none => rfl
  | some pair =>
    obtain ⟨live, claim, eq, after, before, _, _, joint, _⟩ :=
      (Inv.refuteEarlier_iff (f := pair.1) (next := pair.2)).mp ran
    cases eq
    exact absurd before (Nat.not_lt_of_ge (first.2.2 r.sn (one t r joint) after))

/-- Given any claim, when the earlier refutation presents a rotation at or
below the tip, or at or above the claimed sequence number, then it is
refused. -/
theorem refuteEarlier_refuses_outside_the_interval
    (outside : r.sn ≤ l.sn ∨ c.rotation.sn ≤ r.sn) :
    stepFn p e (.refuteEarlier r who) t (.checkpointClaimed l c) = none := by
  cases ran : stepFn p e (.refuteEarlier r who) t (.checkpointClaimed l c) with
  | none => rfl
  | some pair =>
    obtain ⟨live, claim, eq, after, before, _⟩ :=
      (Inv.refuteEarlier_iff (f := pair.1) (next := pair.2)).mp ran
    cases eq
    rcases outside with low | high
    · exact absurd after (Nat.not_lt_of_ge low)
    · exact absurd before (Nat.not_lt_of_ge high)

/-- Given a successful earlier refutation, when the same rotation is submitted
to the same checkpoint with no claim open, then the ordinary advance accepts it
with the same successor and the same premium. The earlier refutation can use
such a rotation to close a claim; it moves the checkpoint no further than an
advance already can. -/
theorem earlier_refutation_is_an_ordinary_advance
    (ok : stepFn p e (.refuteEarlier r who) t (.checkpointClaimed l c) = some (f, next)) :
    stepFn p e (.base (.rotate r.sn .keep who)) t (.base (.checkpointLive l)) =
      some ({ base := f.base }, next) := by
  obtain ⟨live, claim, eq, after, _, _, _, joint, rfl, rfl⟩ := Inv.refuteEarlier_iff.mp ok
  cases eq
  have read : (e.snapshot t).rotationTo l.epoch l.sn r.sn = true := by
    simp only [SEnv.jointBy, Bool.and_eq_true] at joint; exact joint.2
  simp [stepFn, keep_result, read, after]

/-- Given a successful earlier refutation, then the earlier rotation had its
joint receipts. A rotation without them refutes nothing. -/
theorem earlier_refutation_needs_joint_receipts
    (ok : stepFn p e (.refuteEarlier r who) t (.checkpointClaimed l c) = some (f, next)) :
    e.jointBy t l r = true := by
  obtain ⟨live, claim, eq, _, _, _, _, joint, _⟩ := Inv.refuteEarlier_iff.mp ok
  cases eq
  exact joint

#print axioms Inv.base_iff
#print axioms Inv.suspend_iff
#print axioms Inv.claimed_base_iff
#print axioms Inv.refute_iff
#print axioms Inv.settle_iff
#print axioms Inv.suspended_base_iff
#print axioms Inv.lift_iff
#print axioms Inv.refuteEarlier_iff
#print axioms Inv.replay_cons_iff
#print axioms jointBy_iff
#print axioms jointBy_monotone
#print axioms open_claim_backed
#print axioms suspended_backed
#print axioms stake_iff_claim
#print axioms refuter_wins
#print axioms advance_refutes
#print axioms refuted_claim_never_settles
#print axioms settlement_enabled
#print axioms suspension_only_by_settlement
#print axioms late_receipts_lift
#print axioms conviction_during_claim_returns_stake
#print axioms claim_never_shields_duplicity
#print axioms stake_never_lost_silently
#print axioms refuted_stake_split
#print axioms self_refutation_costs
#print axioms consumers_iff
#print axioms value_conserved
#print axioms suspension_is_not_conviction
#print axioms earlier_refuter_wins
#print axioms suspension_from_base_needs_a_new_claim
#print axioms earlier_self_refutation_costs
#print axioms duplicity_needs_one_sequence_number
#print axioms different_sequence_numbers_are_not_duplicity
#print axioms conviction_accepts_only_the_tips_sequence_number
#print axioms conviction_refuses_another_sequence_number
#print axioms single_log_refuses_earlier_refutation
#print axioms refuteEarlier_refuses_outside_the_interval
#print axioms earlier_refutation_is_an_ordinary_advance
#print axioms earlier_refutation_needs_joint_receipts

end CardanoKeri.Checkpoint.Suspension
