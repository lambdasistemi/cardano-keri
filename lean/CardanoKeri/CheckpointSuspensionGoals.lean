import CardanoKeri.CheckpointGoals
import CardanoKeri.CheckpointEventHistory

/-! # Checkpoint suspension guarantees (#734)

Each equivalence specifies acceptance in both directions. Fix the given
inputs, submit the named spend and compare the entire flow and successor.
The local Step in the base cases includes all of Checkpoint's guards.
Histories start at `keyUnknown` unless the statement supplies a prefix explicitly.

The claim is checked as a script can check it. While it is open, the checkpoint
accepts every rotation it would accept with no claim, whatever its sequence
number, and that rotation refutes the claim; concrete stories are in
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
        | .rotate _ _ payee =>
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
    simp only [stepFn, refutation, T7_step_iff_stepFn]
    cases h : Checkpoint.stepFn p.base (e.snapshot t) (.rotate target op payee) t (.checkpointLive l) with
    | none => simp
    | some pair =>
      rcases pair with ⟨flow, out⟩
      simp <;> grind
  | convict => simp [stepFn, Option.map_eq_some_iff, T7_step_iff_stepFn] <;> grind
  | _ => simp [stepFn]

/-- Given any state, when a rotation is presented to refute, then exactly an
open claim and a rotation after the tip that opens the committed next keys, is
signed and is jointly confirmed, whatever its number, advance the checkpoint to
it, paying the usual premium if funded, donating the treasury amount and paying
the refuter the rest of the stake, at any time before settlement (R12–R15). -/
theorem refute_iff :
    stepFn p e (.refute r who) t s = some (f, next) ↔
      ∃ live claim, s = .checkpointClaimed live claim ∧ live.sn < r.sn ∧
        e.opensNext live.epoch live.sn r = true ∧ e.signed r = true ∧ e.jointBy t live r = true ∧
        f = { base := { hunter := p.base.premium live who }, stakeOut := some (who, claim.stake - p.treasuryAmount),
              donation := p.treasuryAmount } ∧
        next = .base (.checkpointLive (live.rotated p.base r.sn)) := by
  cases s with
  | checkpointClaimed live claim =>
    simp [stepFn, Checkpoint.Suspension.refute, refutation, guard, keep_result, SEnv.jointBy]
    split <;> simp [failure] <;> (try split) <;> grind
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

/-- Given a trace prefix, when another spend precedes a suffix, then time
is ordered, that spend succeeds and replay continues at its output. -/
theorem replay_cons_iff {rest : History} :
    replay p e t s ((u, a) :: rest) = some next ↔
      t ≤ u ∧ ∃ flow out,
        stepFn p e a u s = some (flow, out) ∧ replay p e u out rest = some next := by
  simp only [replay]
  by_cases time : t ≤ u <;> simp [guard, time, Option.bind_eq_some_iff]

end Inv

private theorem snapshot_rotationTo {target : Seq} :
    (e.snapshot t).rotationTo l.epoch l.sn target =
      (e.available t l.epoch l.sn target && e.env.rotationTo l.epoch l.sn target) := by
  by_cases h : e.available t l.epoch l.sn target = true <;>
    simp [Env.rotationTo, Attestation.AdvanceReads.attested, SEnv.snapshot, h]

/-- Given an event, when joint evidence is read, then both the attested
spend and that digest's receipts by the slot are necessary and sufficient. -/
theorem jointBy_iff :
    e.jointBy t l r = true ↔ e.env.rotationTo l.epoch l.sn r.sn = true ∧
      ∃ first, e.confirmation l.epoch l.sn r.sn = some (r.digest, first) ∧ first ≤ t := by
  simp only [SEnv.jointBy, snapshot_rotationTo, SEnv.names, SEnv.available]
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
  | suspend =>
    obtain ⟨live, rfl, hf, hs, h1, h2, _, rfl⟩ := Inv.suspend_iff.mp ok
    exact ⟨v, ⟨hf, hs, h1, h2⟩, rfl⟩
  | refute =>
    obtain ⟨live, claim, rfl, after, _, _, _, _, rfl⟩ := Inv.refute_iff.mp ok
    exact Nat.le_trans v.1 (Nat.le_of_lt after)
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
        obtain ⟨_, rfl⟩ := effects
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
  exact Inv.refute_iff.mpr ⟨l, c, rfl, h.2.1, h.2.2.1, h.2.2.2, joint, by rw [stake], rfl⟩

/-- Given a rotation after the tip, committed, signed and jointly confirmed,
whatever its number, when anyone submits it before settlement, even after
maturity, then it refutes the claim and takes what the treasury does not. -/
theorem confirmed_rotation_refutes (reach : Reachable p e (.checkpointClaimed l c))
    (after : l.sn < r.sn)
    (opens : e.opensNext l.epoch l.sn r = true) (signs : e.signed r = true)
    (joint : e.jointBy t l r = true) (payee : Addr) :
    stepFn p e (.refute r payee) t (.checkpointClaimed l c) =
      some ({ base := { hunter := p.base.premium l payee },
              stakeOut := some (payee, p.stake - p.treasuryAmount),
              donation := p.treasuryAmount },
            .base (.checkpointLive (l.rotated p.base r.sn))) := by
  have stake := (valid_reachable reach).2.2
  exact Inv.refute_iff.mpr ⟨l, c, rfl, after, opens, signs, joint, by rw [stake], rfl⟩

/-- Given a claim, when an advance succeeds, whatever number it goes to, then
it refutes the claim and splits the stake with the rotator (R12, R19). -/
theorem advance_refutes {target : Seq} {op : BondOp}
    (ok : stepFn p e (.base (.rotate target op who)) t (.checkpointClaimed l c) = some (f, next)) :
    l.sn < target ∧ (e.snapshot t).rotationTo l.epoch l.sn target = true ∧
    f.stakeOut = some (who, c.stake - p.treasuryAmount) ∧ f.donation = p.treasuryAmount ∧
    next.withoutClaim.sn? = some target ∧ next.stakeHeld = 0 := by
  obtain ⟨flow, out, step, rfl, rfl⟩ := Inv.claimed_base_iff.mp ok
  cases step <;> simp_all [SState.withoutClaim, State.sn?, SState.stakeHeld]

/-- Given a claim, when it is resolved by a rotation at the claimed number or
past it, by a refutation or by an advance, then no later history can settle it,
even after another claim (R19). A refutation at a lower number leaves the
claimed number ahead: that rotation can be claimed again, with a new stake
(`Witnesses.refuted_rotation_can_be_claimed_again`). -/
theorem refuted_claim_never_settles {rest : History} {out : SState}
    (how : (∃ r, a = .refute r who ∧ c.rotation.sn ≤ r.sn) ∨
      ∃ target op, a = .base (.rotate target op who) ∧ c.rotation.sn ≤ target)
    (ok : stepFn p e a t (.checkpointClaimed l c) = some (f, next))
    (later : replay p e t next rest = some out) :
    (∀ live, out ≠ .checkpointSuspended live c.rotation) ∧
    (∀ live claim, out = .checkpointClaimed live claim → c.rotation.sn < claim.rotation.sn) := by
  have start : valid p e c.rotation.sn next := by
    rcases how with ⟨r, rfl, past⟩ | ⟨target, op, rfl, past⟩
    · obtain ⟨live, claim, eq, _, _, _, _, _, rfl⟩ := Inv.refute_iff.mp ok
      exact past
    · obtain ⟨flow, live, step, _, rfl⟩ := Inv.claimed_base_iff.mp ok
      cases step <;> exact past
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
  | refute =>
    obtain ⟨_, _, _, _, _, _, _, _, rfl⟩ := Inv.refute_iff.mp ok
    exact .inr (.inr ⟨_, rfl⟩)
  | base act =>
    obtain ⟨_, out, _, effects⟩ := Inv.claimed_base_iff.mp ok
    cases act with
    | rotate => exact .inr (.inr ⟨_, effects.2⟩)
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

/-- Given a suspension on a rotation that never has joint receipts, when any
later history without a conviction runs, then the checkpoint is still suspended
on the same rotation at the same position. No other rotation lifts it, however
well confirmed. -/
theorem unconfirmed_suspension_is_permanent {h : History} {out : SState}
    (never : ∀ u, e.jointBy u l r = false)
    (unconvicted : ∀ u payee commitment, (u, SAction.base (.convict payee commitment)) ∉ h)
    (done : replay p e t (.checkpointSuspended l r) h = some out) :
    ∃ live, out = .checkpointSuspended live r ∧ live.epoch = l.epoch ∧ live.sn = l.sn := by
  induction h generalizing t l with
  | nil =>
    simp [replay] at done
    exact ⟨l, done.symm, rfl, rfl⟩
  | cons pair rest ih =>
    obtain ⟨u, act⟩ := pair
    obtain ⟨_, flow, mid, step, tail⟩ := Inv.replay_cons_iff.mp done
    have kept : ∃ live, mid = .checkpointSuspended live r ∧
        live.epoch = l.epoch ∧ live.sn = l.sn := by
      cases act with
      | suspend => simp [Inv.suspend_iff] at step
      | refute => simp [Inv.refute_iff] at step
      | settle => simp [Inv.settle_iff] at step
      | lift rotation payee =>
        obtain ⟨live, eq, _, joint, _⟩ := Inv.lift_iff.mp step
        cases eq
        exact absurd joint (by simp [never u])
      | base action =>
        have effects := Inv.suspended_base_iff.mp step
        cases action with
        | topUp | poison =>
          obtain ⟨_, live, run, _, rfl⟩ := effects
          cases run
          exact ⟨_, rfl, rfl, rfl⟩
        | convict payee commitment =>
          exact absurd List.mem_cons_self (unconvicted u payee commitment)
        | register | rotate | freeze => exact effects.elim
    obtain ⟨live, rfl, epoch, sn⟩ := kept
    have never' : ∀ v, e.jointBy v live r = false := by
      intro v
      have plain := never v
      simp only [SEnv.jointBy, SEnv.names, epoch, sn] at plain ⊢
      exact plain
    obtain ⟨last, eq, epoch', sn'⟩ := ih never'
      (fun v payee commitment held =>
        unconvicted v payee commitment (List.mem_cons_of_mem _ held)) tail
    exact ⟨last, eq, epoch'.trans epoch, sn'.trans sn⟩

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
  | suspend =>
    obtain ⟨live, rfl, _, _, _, _, rfl, rfl⟩ := Inv.suspend_iff.mp ok
    balance_step
  | settle =>
    obtain ⟨live, claim, rfl, _, rfl, rfl⟩ := Inv.settle_iff.mp ok
    have unfrozen := (open_claim_backed reach).1
    balance_step
  | refute =>
    obtain ⟨live, claim, rfl, _, _, _, _, rfl, rfl⟩ := Inv.refute_iff.mp ok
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
        obtain ⟨rfl, rfl⟩ := effects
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
at settlement, or to the suspender at conviction. -/
theorem stake_never_lost_silently (reach : Reachable p e (.checkpointClaimed l c))
    (ok : stepFn p e a t (.checkpointClaimed l c) = some (f, next)) :
    f.stakeIn = 0 ∧
    ((∃ live, next = .checkpointClaimed live c ∧ f.stakeOut = none ∧ f.donation = 0) ∨
     (next.stakeHeld = 0 ∧ c.stake = p.stake ∧
       ((∃ payee, ((∃ rotation, a = .refute rotation payee) ∨
             (∃ target op, a = .base (.rotate target op payee))) ∧
           f.donation = p.treasuryAmount ∧
           f.stakeOut = some (payee, c.stake - f.donation) ∧ c.stake - f.donation + f.donation = c.stake) ∨
        (a = .settle ∧ f.stakeOut = some (c.suspender, c.stake) ∧ f.donation = 0) ∨
        (∃ payee commitment, a = .base (.convict payee commitment) ∧
          f.stakeOut = some (c.suspender, c.stake) ∧ f.donation = 0)))) := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.1
  have covered := p.hcovered
  have split : c.stake - p.treasuryAmount + p.treasuryAmount = c.stake := by omega'
  cases a with
  | suspend => simp [Inv.suspend_iff] at ok
  | lift => simp [Inv.lift_iff] at ok
  | refute rotation payee =>
    obtain ⟨_, _, eq, _, _, _, _, rfl, rfl⟩ := Inv.refute_iff.mp ok
    cases eq
    exact ⟨rfl, .inr ⟨rfl, stake, .inl ⟨payee, .inl ⟨rotation, rfl⟩, rfl, rfl, split⟩⟩⟩
  | settle =>
    obtain ⟨_, _, eq, _, rfl, rfl⟩ := Inv.settle_iff.mp ok
    cases eq
    exact ⟨rfl, .inr ⟨rfl, stake, .inr (.inl ⟨rfl, rfl, rfl⟩)⟩⟩
  | base act =>
    obtain ⟨flow, out, _, effects⟩ := Inv.claimed_base_iff.mp ok
    cases act with
    | rotate target op payee =>
      obtain ⟨rfl, rfl⟩ := effects
      exact ⟨rfl, .inr ⟨rfl, stake, .inl ⟨payee, .inr ⟨target, op, rfl⟩, rfl, rfl, split⟩⟩⟩
    | topUp | poison =>
      obtain ⟨live, _, rfl, rfl⟩ := effects
      exact ⟨rfl, .inl ⟨live, rfl, rfl, rfl⟩⟩
    | convict payee commitment =>
      obtain ⟨rfl, rfl⟩ := effects
      exact ⟨rfl, .inr ⟨rfl, stake, .inr (.inr ⟨payee, commitment, rfl, rfl, rfl⟩)⟩⟩
    | register | freeze => exact effects.elim

/-- Given a reachable claim, when a spend refutes it, by a refutation or by an
advance, then the treasury amount, which is more than nothing, is donated to the
registry's treasury and the refuter gets exactly the rest of the stake. -/
theorem refuted_stake_split (reach : Reachable p e (.checkpointClaimed l c))
    (how : (∃ rotation, a = .refute rotation who) ∨ ∃ target op, a = .base (.rotate target op who))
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
    rcases how with ⟨rotation, rfl⟩ | ⟨target, op, rfl⟩
    · obtain ⟨_, _, eq, _, _, _, _, rfl, _⟩ := Inv.refute_iff.mp ok
      cases eq
      exact ⟨rfl, rfl⟩
    · have split := advance_refutes ok
      exact ⟨split.2.2.1, split.2.2.2.1⟩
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

/-- Given a reachable claim, when the claimant refutes it or advances it, then
everything that spend pays the claimant's address is what the same rotation pays
it with no claim open, plus the stake less the treasury amount. Having locked
the stake, it ends worse off than never claiming by exactly the treasury
amount. -/
theorem self_refutation_costs {target : Seq} {op : BondOp}
    (reach : Reachable p e (.checkpointClaimed l c))
    (how : (∃ rotation : Rotation, a = .refute rotation c.suspender ∧ target = rotation.sn ∧ op = .keep) ∨
      a = .base (.rotate target op c.suspender))
    (ok : stepFn p e a t (.checkpointClaimed l c) = some (f, next)) :
    ∃ plain out,
      stepFn p e (.base (.rotate target op c.suspender)) t (.base (.checkpointLive l)) =
        some (plain, out) ∧
      f.receivedBy c.suspender = plain.receivedBy c.suspender + (p.stake - p.treasuryAmount) ∧
      plain.receivedBy c.suspender + c.stake =
        f.receivedBy c.suspender + p.treasuryAmount ∧
      0 < p.treasuryAmount := by
  have stake : c.stake = p.stake := (open_claim_backed reach).2.2.2.2.1
  have paid : ∃ plain out,
      Checkpoint.stepFn p.base (e.snapshot t) (.rotate target op c.suspender) t
        (.checkpointLive l) = some (plain, out) ∧
      f = ⟨plain, 0, some (c.suspender, c.stake - p.treasuryAmount), p.treasuryAmount⟩ := by
    rcases how with ⟨rotation, rfl, rfl, rfl⟩ | rfl
    · obtain ⟨live, claim, eq, after, _, _, joint, rfl, _⟩ := Inv.refute_iff.mp ok
      cases eq
      have read : (e.snapshot t).rotationTo l.epoch l.sn rotation.sn = true := by
        simp only [SEnv.jointBy, Bool.and_eq_true] at joint; exact joint.2
      exact ⟨{ hunter := p.base.premium l c.suspender },
        .checkpointLive (l.rotated p.base rotation.sn), by simp [keep_result, read, after], rfl⟩
    · have spent : refutation p e t l c target op c.suspender = some (f, next) := by
        simpa [stepFn] using ok
      cases h : Checkpoint.stepFn p.base (e.snapshot t) (.rotate target op c.suspender) t
          (.checkpointLive l) with
      | none => simp [refutation, h] at spent
      | some pair =>
        rcases pair with ⟨plain, out⟩
        refine ⟨plain, out, rfl, ?_⟩
        simp [refutation, h] at spent
        exact spent.1.symm
  obtain ⟨plain, out, ran, rfl⟩ := paid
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
  | suspend =>
    obtain ⟨live, rfl, _, _, _, _, rfl, rfl⟩ := Inv.suspend_iff.mp ok
    exact ⟨live, live, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  | settle =>
    obtain ⟨live, claim, rfl, _, rfl, rfl⟩ := Inv.settle_iff.mp ok
    exact ⟨live, live, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  | refute =>
    obtain ⟨live, claim, rfl, _, _, _, _, rfl, rfl⟩ := Inv.refute_iff.mp ok
    refine ⟨live, _, rfl, rfl, rfl, rfl, rfl, rfl, ?_⟩
    by_cases paid : p.base.P ≤ live.pool <;> simp [Params.premium, paid, Payment?.dreg]
  | lift =>
    obtain ⟨live, rfl, _, _, rfl, rfl⟩ := Inv.lift_iff.mp ok
    refine ⟨live, _, rfl, rfl, rfl, rfl, rfl, rfl, ?_⟩
    by_cases paid : p.base.P ≤ live.pool <;> simp [Params.premium, paid, Payment?.dreg]

/-! ## Two rotations at different sequence numbers are never duplicity

A refuting rotation at another number than the claimed one is no duplicity with
it: a conviction needs one sequence number. -/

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

/-- A conviction is judged the same from the live, the claimed and the
suspended state: the claim and the suspension neither widen nor narrow the
rival that is accepted. -/
theorem conviction_is_judged_alike_in_every_form {commitment : Commitment} :
    (stepFn p e (.base (.convict who commitment)) t (.checkpointClaimed l c)).isSome =
      (stepFn p e (.base (.convict who commitment)) t (.base (.checkpointLive l))).isSome ∧
    (stepFn p e (.base (.convict who commitment)) t (.checkpointSuspended l r)).isSome =
      (stepFn p e (.base (.convict who commitment)) t (.base (.checkpointLive l))).isSome := by
  have frozenAlike : (Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t
        (.checkpointLive { l with frozen := true })).isSome =
      (Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t (.checkpointLive l)).isSome := by
    by_cases h : (e.snapshot t).acceptsRival l.epoch l.sn = true ∧
        commitment.entitles (e.snapshot t) l who t
    · have h' : (e.snapshot t).acceptsRival l.epoch l.sn = true ∧
          commitment.entitles (e.snapshot t) { l with frozen := true } who t := h
      simp only [Checkpoint.stepFn, if_pos h, if_pos h', Option.isSome_some]
    · have h' : ¬ ((e.snapshot t).acceptsRival l.epoch l.sn = true ∧
          commitment.entitles (e.snapshot t) { l with frozen := true } who t) := h
      simp only [Checkpoint.stepFn, if_neg h, if_neg h']
  constructor
  · simp only [stepFn, Option.isSome_map]
  · simp only [stepFn, Option.isSome_map]
    exact frozenAlike

/-- Given a live checkpoint of a registry with a fault bound, as its tips say,
and every rival its environment offers carrying fewer receipts of the previous
roster than the minimum, when anyone convicts it from the live, the claimed
or the suspended checkpoint, then the spend is refused. These machines hold no
registry's rule of their own: they trust the tip they are given. -/
theorem bounded_registry_refuses_short_rival_in_every_form {commitment : Commitment}
    {policy : JointWitnessRotation.Policy}
    (short : ∀ comparison, e.env.comparison l.epoch l.sn = some comparison →
      ∃ previous, comparison.tip.previous = some previous ∧ comparison.tip.profile = .joint policy ∧
        (JointWitnessRotation.outgoing previous comparison.rival).length <
          policy.required previous.witnesses.length) :
    stepFn p e (.base (.convict who commitment)) t (.base (.checkpointLive l)) = none ∧
    stepFn p e (.base (.convict who commitment)) t (.checkpointClaimed l c) = none ∧
    stepFn p e (.base (.convict who commitment)) t (.checkpointSuspended l r) = none := by
  have no : e.env.acceptsRival l.epoch l.sn = false := by
    cases found : e.env.comparison l.epoch l.sn with
    | none => simp [Env.acceptsRival, found]
    | some comparison =>
      obtain ⟨previous, carried, bounded, few⟩ := short comparison found
      have refused := CheckpointConviction.bounded_registry_refuses_rival_short_of_quorum
        carried bounded few
      simp [Env.acceptsRival, found, CheckpointConviction.Comparison.acceptsAt, refused]
  have refused : ∀ live : Live, live.epoch = l.epoch → live.sn = l.sn →
      Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t (.checkpointLive live) = none := by
    intro live epoch sn
    have same : (e.snapshot t).acceptsRival live.epoch live.sn = false := by
      rw [epoch, sn]; exact no
    simp [Checkpoint.stepFn, same]
  simp [stepFn, refused l rfl rfl, refused { l with frozen := true } rfl rfl]

/-! ## The bounds and limits of the refutation -/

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

/-- The establishment events of one event log, newest first, as their signed bodies. -/
def establishmentEvents : EventHistory → List Content
  | .inception event _ => [event.event]
  | .rotation previous event => event.event :: establishmentEvents previous

/-- The log reads as a KERI log: its numbers rise, and each rotation reveals at
least one key, and only keys that the event before it committed as next. -/
def RevealsCommitted : EventHistory → Prop
  | .inception .. => True
  | .rotation previous event =>
      (∀ older ∈ establishmentEvents previous, older.sn < event.event.sn) ∧
        event.event.keys ≠ [] ∧
        (∀ k ∈ event.event.keys, k ∈ previous.writer.event.nextKeys) ∧
        RevealsCommitted previous

/-- No key is committed twice anywhere in the log. -/
def NoKeyCommittedTwice (log : EventHistory) : Prop :=
  ((establishmentEvents log).flatMap (·.nextKeys)).Nodup

/-- The keys the checkpoint at this position commits as next are the keys the
log's event at its number committed: a rotation of the log that opens them
reveals only those keys. -/
def CommittedAsLogged (e : SEnv) (l : Live) (log : EventHistory) : Prop :=
  ∃ atTip ∈ establishmentEvents log, atTip.sn = l.sn ∧
    ∀ ev ∈ establishmentEvents log, ∀ r : Rotation, r.sn = ev.sn →
      e.opensNext l.epoch l.sn r = true → ∀ k ∈ ev.keys, k ∈ atTip.nextKeys

private theorem establishmentSns_eq_map (log : EventHistory) :
    establishmentSns log = (establishmentEvents log).map (·.sn) := by
  induction log <;> simp [establishmentSns, establishmentEvents, *]

private theorem writer_is_an_event (log : EventHistory) :
    log.writer.event ∈ establishmentEvents log := by
  cases log <;> simp [EventHistory.writer, establishmentEvents]

private theorem numbers_at_most_the_newest :
    ∀ log : EventHistory, RevealsCommitted log →
      ∀ s ∈ establishmentSns log, s ≤ log.writer.event.sn
  | .inception event _, _, s, member => by
      simp [establishmentSns] at member
      simp [EventHistory.writer, member]
  | .rotation previous event, reveals, s, member => by
      obtain ⟨newer, _, _, _⟩ := reveals
      rcases List.mem_cons.mp member with rfl | older
      · exact Nat.le_refl _
      · rw [establishmentSns_eq_map] at older
        obtain ⟨o, om, rfl⟩ := List.mem_map.mp older
        exact Nat.le_of_lt (newer o om)

private theorem same_event_of_shared_key {k : Nat} {a b : Content}
    (ka : k ∈ a.nextKeys) (kb : k ∈ b.nextKeys) :
    ∀ events : List Content, (events.flatMap (·.nextKeys)).Nodup →
      a ∈ events → b ∈ events → a = b
  | [], _, ha, _ => by cases ha
  | x :: xs, once, ha, hb => by
      rw [List.flatMap_cons] at once
      obtain ⟨_, rest, apart⟩ := List.pairwise_append.mp once
      rcases List.mem_cons.mp ha with ea | ea <;> rcases List.mem_cons.mp hb with eb | eb
      · rw [ea, eb]
      · exact absurd rfl (apart k (by rw [← ea]; exact ka) k (List.mem_flatMap.mpr ⟨b, eb, kb⟩))
      · exact absurd rfl (apart k (by rw [← eb]; exact kb) k (List.mem_flatMap.mpr ⟨a, ea, ka⟩))
      · exact same_event_of_shared_key ka kb xs rest ea eb

/- A later event of the log that opens the tip's commitment is the first one
after the tip: it reveals a key that both the tip and the event before it
committed, and no key is committed twice. -/
private theorem opening_event_is_first {atTip ev : Content} (after : atTip.sn < ev.sn)
    (opens : ∀ k ∈ ev.keys, k ∈ atTip.nextKeys) :
    ∀ log : EventHistory, RevealsCommitted log → NoKeyCommittedTwice log →
      atTip ∈ establishmentEvents log → ev ∈ establishmentEvents log →
      ∀ s ∈ establishmentSns log, atTip.sn < s → ev.sn ≤ s
  | .inception event _, _, _, mem, found, _, _, _ => by
      simp [establishmentEvents] at mem found
      rw [mem, found] at after
      exact absurd after (Nat.lt_irrefl _)
  | .rotation previous event, reveals, once, mem, found, s, member, above => by
      obtain ⟨newer, revealed, committed, older⟩ := reveals
      have both := once
      simp only [NoKeyCommittedTwice, establishmentEvents, List.flatMap_cons] at both
      have oncePrevious : NoKeyCommittedTwice previous := (List.pairwise_append.mp both).2.1
      rcases List.mem_cons.mp found with newest | found
      · subst newest
        have tip : atTip ∈ establishmentEvents previous := by
          rcases List.mem_cons.mp mem with isNewest | mem
          · subst isNewest
            exact absurd after (Nat.lt_irrefl _)
          · exact mem
        obtain ⟨k, key⟩ := List.exists_mem_of_ne_nil _ revealed
        have same : atTip = previous.writer.event :=
          same_event_of_shared_key (opens k key) (committed k key) _ oncePrevious tip
            (writer_is_an_event previous)
        rcases List.mem_cons.mp member with rfl | member
        · exact Nat.le_refl _
        · have low := numbers_at_most_the_newest previous older s member
          rw [← same] at low
          exact absurd above (Nat.not_lt_of_ge low)
      · have tip : atTip ∈ establishmentEvents previous := by
          rcases List.mem_cons.mp mem with isNewest | mem
          · subst isNewest
            exact absurd (newer ev found) (Nat.not_lt_of_ge (Nat.le_of_lt after))
          · exact mem
        rcases List.mem_cons.mp member with rfl | member
        · exact Nat.le_of_lt (newer ev found)
        · exact opening_event_is_first after opens previous older oncePrevious tip found
            s member above

private theorem opens_only_at_the_first {log : EventHistory} (reveals : RevealsCommitted log)
    (once : NoKeyCommittedTwice log) (commits : CommittedAsLogged e l log)
    (first : FirstAfter log l.sn c.rotation.sn) (logged : r.sn ∈ establishmentSns log)
    (after : l.sn < r.sn) (opens : e.opensNext l.epoch l.sn r = true) :
    r.sn = c.rotation.sn := by
  obtain ⟨atTip, mem, atSn, reads⟩ := commits
  have listed := logged
  rw [establishmentSns_eq_map] at listed
  obtain ⟨ev, found, evSn⟩ := List.mem_map.mp listed
  have evSn : ev.sn = r.sn := evSn
  have later : atTip.sn < ev.sn := by rw [atSn, evSn]; exact after
  have low := opening_event_is_first later (reads ev found r evSn.symm opens) log reveals once
    mem found c.rotation.sn first.1 (by rw [atSn]; exact first.2.1)
  rw [evSn] at low
  exact Nat.le_antisymm low (first.2.2 r.sn logged after)

/-- Given an advance read that passes to a number, then some rotation at that
number is jointly confirmed. -/
theorem advance_read_is_joint {target : Seq}
    (read : (e.snapshot t).rotationTo l.epoch l.sn target = true) :
    ∃ rotation : Rotation, rotation.sn = target ∧ e.jointBy t l rotation = true := by
  have both := read
  rw [snapshot_rotationTo, Bool.and_eq_true] at both
  obtain ⟨row, present⟩ : ∃ row, e.confirmation l.epoch l.sn target = some row := by
    cases found : e.confirmation l.epoch l.sn target with
    | none => simp [SEnv.available, found] at both
    | some row => exact ⟨row, rfl⟩
  exact ⟨⟨target, row.1⟩, rfl, by simp [SEnv.jointBy, SEnv.names, present, read]⟩

/-- Given one log with no key committed twice and a claim on the first
establishment event after the tip, when anyone presents a refutation at another
number, at any time, then it is refused. With keys used again a later rotation
refutes (`Witnesses.later_rotation_with_reused_keys_refutes`). -/
theorem single_log_refuses_refutation_at_another_number {log : EventHistory}
    (one : SingleLog e l log) (first : FirstAfter log l.sn c.rotation.sn)
    (reveals : RevealsCommitted log) (once : NoKeyCommittedTwice log)
    (commits : CommittedAsLogged e l log) (other : r.sn ≠ c.rotation.sn) :
    stepFn p e (.refute r who) t (.checkpointClaimed l c) = none := by
  cases ran : stepFn p e (.refute r who) t (.checkpointClaimed l c) with
  | none => rfl
  | some pair =>
    obtain ⟨live, claim, eq, after, opens, _, joint, _⟩ :=
      (Inv.refute_iff (f := pair.1) (next := pair.2)).mp ran
    cases eq
    exact absurd (opens_only_at_the_first reveals once commits first (one t r joint) after opens)
      other

/-- Given the same log and claim, when anyone advances to another number, which
is the other way to refute, then it is refused. The model reads an advance as
attested or not and does not show what the attestation checked, so this takes
one more premise: from this position, joint evidence exists only for rotations
that open its commitment. -/
theorem single_log_refuses_advance_to_another_number {log : EventHistory} {target : Seq}
    {op : BondOp} (one : SingleLog e l log) (first : FirstAfter log l.sn c.rotation.sn)
    (reveals : RevealsCommitted log) (once : NoKeyCommittedTwice log)
    (commits : CommittedAsLogged e l log)
    (readsOpen : ∀ slot rotation, e.jointBy slot l rotation = true →
      e.opensNext l.epoch l.sn rotation = true)
    (other : target ≠ c.rotation.sn) :
    stepFn p e (.base (.rotate target op who)) t (.checkpointClaimed l c) = none := by
  cases ran : stepFn p e (.base (.rotate target op who)) t (.checkpointClaimed l c) with
  | none => rfl
  | some pair =>
    obtain ⟨after, read, _⟩ := advance_refutes (f := pair.1) (next := pair.2) ran
    obtain ⟨rotation, rfl, joint⟩ := advance_read_is_joint read
    exact absurd (opens_only_at_the_first reveals once commits first (one t rotation joint) after
      (readsOpen t rotation joint)) other

/-- Given any claim, when a refutation presents a rotation at or below the tip,
then it is refused. There is no upper bound. -/
theorem refute_refuses_at_or_below_the_checkpoint (low : r.sn ≤ l.sn) :
    stepFn p e (.refute r who) t (.checkpointClaimed l c) = none := by
  cases ran : stepFn p e (.refute r who) t (.checkpointClaimed l c) with
  | none => rfl
  | some pair =>
    obtain ⟨live, claim, eq, after, _⟩ :=
      (Inv.refute_iff (f := pair.1) (next := pair.2)).mp ran
    cases eq
    exact absurd after (Nat.not_lt_of_ge low)

/-- Given a claim, when an advance is submitted, then it is accepted exactly when
the same checkpoint with no claim accepts it, with the same successor, and the
only difference is the stake: the treasury amount is donated and the rest goes
to the one who advances. -/
theorem claimed_advance_iff_ordinary {target : Seq} {op : BondOp} :
    stepFn p e (.base (.rotate target op who)) t (.checkpointClaimed l c) = some (f, next) ↔
      ∃ flow, stepFn p e (.base (.rotate target op who)) t (.base (.checkpointLive l)) =
          some ({ base := flow }, next) ∧
        f = ⟨flow, 0, some (who, c.stake - p.treasuryAmount), p.treasuryAmount⟩ := by
  cases h : Checkpoint.stepFn p.base (e.snapshot t) (.rotate target op who) t (.checkpointLive l) with
  | none => simp [stepFn, refutation, h]
  | some pair =>
    rcases pair with ⟨flow, out⟩
    simp [stepFn, refutation, h] <;> grind

/-- Given a successful refutation, when the same rotation is submitted to the
same checkpoint with no claim open, then the ordinary advance accepts it with the
same successor and the same premium. A refutation moves the checkpoint no further
than an advance already can. -/
theorem refutation_is_an_ordinary_advance
    (ok : stepFn p e (.refute r who) t (.checkpointClaimed l c) = some (f, next)) :
    stepFn p e (.base (.rotate r.sn .keep who)) t (.base (.checkpointLive l)) =
      some ({ base := f.base }, next) := by
  obtain ⟨live, claim, eq, after, _, _, joint, rfl, rfl⟩ := Inv.refute_iff.mp ok
  cases eq
  have read : (e.snapshot t).rotationTo l.epoch l.sn r.sn = true := by
    simp only [SEnv.jointBy, Bool.and_eq_true] at joint; exact joint.2
  simp [stepFn, keep_result, read, after]

/-- Given a successful refutation, then the rotation had its joint receipts. A
rotation without them refutes nothing. -/
theorem refutation_needs_joint_receipts
    (ok : stepFn p e (.refute r who) t (.checkpointClaimed l c) = some (f, next)) :
    e.jointBy t l r = true := by
  obtain ⟨live, claim, eq, _, _, _, joint, _⟩ := Inv.refute_iff.mp ok
  cases eq
  exact joint

/-- Given two environments that differ only in what the log is, when any spend
is submitted, then the answer is the same: no guard knows which rotation belongs
to the log. -/
theorem follows_is_never_read (g : Epoch → Seq → Rotation → Bool) :
    stepFn p { e with follows := g } a t s = stepFn p e a t s := by
  cases a <;> cases s <;> rfl

#print axioms Inv.base_iff
#print axioms Inv.suspend_iff
#print axioms Inv.claimed_base_iff
#print axioms Inv.refute_iff
#print axioms Inv.settle_iff
#print axioms Inv.suspended_base_iff
#print axioms Inv.lift_iff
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
#print axioms unconfirmed_suspension_is_permanent
#print axioms conviction_during_claim_returns_stake
#print axioms claim_never_shields_duplicity
#print axioms stake_never_lost_silently
#print axioms refuted_stake_split
#print axioms self_refutation_costs
#print axioms consumers_iff
#print axioms value_conserved
#print axioms suspension_is_not_conviction
#print axioms confirmed_rotation_refutes
#print axioms suspension_from_base_needs_a_new_claim
#print axioms duplicity_needs_one_sequence_number
#print axioms different_sequence_numbers_are_not_duplicity
#print axioms conviction_accepts_only_the_tips_sequence_number
#print axioms conviction_refuses_another_sequence_number
#print axioms advance_read_is_joint
#print axioms single_log_refuses_refutation_at_another_number
#print axioms single_log_refuses_advance_to_another_number
#print axioms refute_refuses_at_or_below_the_checkpoint
#print axioms claimed_advance_iff_ordinary
#print axioms refutation_is_an_ordinary_advance
#print axioms refutation_needs_joint_receipts
#print axioms follows_is_never_read

end CardanoKeri.Checkpoint.Suspension
