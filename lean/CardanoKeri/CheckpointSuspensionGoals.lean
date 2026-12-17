import CardanoKeri.CheckpointGoals
import CardanoKeri.CheckpointEventHistory

/-! # Checkpoint suspension guarantees (#734)

Each equivalence specifies acceptance in both directions. Fix the given
inputs, submit the named spend and compare the entire flow and successor.
The local Step in the base cases includes all of Checkpoint's guards.
Histories start absent unless the statement supplies a prefix explicitly.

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
    Checkpoint.stepFn p.base env (.rotate target .keep who) t (.present l) =
      if env.rotationTo l.epoch l.sn target = true ∧ l.sn < target then
        some ({ hunter := p.base.premium l who }, .present (l.rotated p.base target))
      else none := by
  by_cases paid : p.base.P ≤ l.pool <;>
    simp [Checkpoint.stepFn, Env.bondOpOk, Live.rotated, Params.premium, paid]

private theorem maintain_iff {act : Action} {wrap : Live → SState} :
    maintain p e t l act wrap = some (f, next) ↔
      ∃ flow out, Step p.base (e.snapshot t) act t (.present l) flow (.present out) ∧
        f = { base := flow } ∧ next = wrap out := by
  simp only [maintain, T7_step_iff_stepFn]
  cases Checkpoint.stepFn p.base (e.snapshot t) act t (.present l) with
  | none => simp
  | some pair =>
    rcases pair with ⟨flow, st⟩
    cases st <;> simp [and_assoc] <;> grind

namespace Inv

/-- Given any ordinary state, when a base action is submitted, then precisely
the existing Step at this slot runs and no stake moves. -/
theorem ordinary_iff {st : State} {act : Action} :
    stepFn p e (.base act) t (.ordinary st) = some (f, next) ↔
      ∃ flow out, Step p.base (e.snapshot t) act t st flow out ∧
        f = { base := flow } ∧ next = .ordinary out := by
  simp [stepFn, Option.map_eq_some_iff, T7_step_iff_stepFn] <;> grind

/-- Given any state, when a party claims, then the live output must still
hold B and a later rotation must open the commitment and be signed. Whether it
is the first establishment event after the tip is not a condition. There is no
pool, receipt or controller participation condition (R11–R18). -/
theorem suspend_iff :
    stepFn p e (.suspend r who) t s = some (f, next) ↔
      ∃ live, s = .ordinary (.present live) ∧ live.frozen = false ∧ live.sn < r.sn ∧
        e.opensNext live.epoch live.sn r = true ∧
        e.signed r = true ∧ f = { stakeIn := p.stake } ∧
        next = .claimed live ⟨who, r, t, p.stake⟩ := by
  sorry

/-- Given a claim, when a base action is presented, then a rotation must
cover that event and splits the stake, and a duplicity conviction runs as it
would with no claim and returns the stake to the suspender. Poison and top-up
retain the claim. Freeze cannot spend the reserved B (R12, R17, R18). -/
theorem claimed_base_iff {act : Action} :
    stepFn p e (.base act) t (.claimed l c) = some (f, next) ↔
      ∃ flow out, Step p.base (e.snapshot t) act t (.present l) flow out ∧
        match act with
        | .rotate target _ payee =>
            target = c.rotation.sn ∧ e.names l c.rotation = true ∧
            f = ⟨flow, 0, some (payee, c.stake - p.treasuryAmount), p.treasuryAmount⟩ ∧ next = .ordinary out
        | .topUp _ | .poison =>
            ∃ live, out = .present live ∧ f = { base := flow } ∧ next = .claimed live c
        | .convict .. =>
            f = { base := flow, stakeOut := some (c.suspender, c.stake) } ∧ next = .ordinary out
        | _ => False := by
  sorry

/-- Given any state, when receipts are presented to refute, then only the
claimed event can advance, paying the usual premium if funded, donating the
treasury amount and paying the refuter the rest of the stake, at any time
before settlement (R12–R15). -/
theorem refute_iff :
    stepFn p e (.refute r who) t s = some (f, next) ↔
      ∃ live claim, s = .claimed live claim ∧ r = claim.rotation ∧ live.sn < r.sn ∧
        e.jointBy t live r = true ∧
        f = { base := { hunter := p.base.premium live who }, stakeOut := some (who, claim.stake - p.treasuryAmount),
              donation := p.treasuryAmount } ∧
        next = .ordinary (.present (live.rotated p.base r.sn)) := by
  sorry

/-- Given any state, when settlement is submitted, then exactly a still
open, mature claim pays B plus the stake and retains the tip (R16–R19). -/
theorem settle_iff :
    stepFn p e .settle t s = some (f, next) ↔
      ∃ live claim, s = .claimed live claim ∧ claim.openedAt + p.window ≤ t ∧
        f = { base := { hunter := some { addr := claim.suspender, b := p.base.B } },
              stakeOut := some (claim.suspender, claim.stake) } ∧
        next = .suspended live claim.rotation := by
  cases s <;> simp [stepFn, eq_comm, and_assoc]

/-- Given a settled suspension, when a base spend succeeds, then it is
ordinary maintenance preserving suspension or a separate duplicity conviction
with no B left to refund. Neither rotation nor freeze bypasses lift (R15–R17). -/
theorem suspended_base_iff {act : Action} :
    stepFn p e (.base act) t (.suspended l r) = some (f, next) ↔
      match act with
      | .topUp _ | .poison =>
          ∃ flow out, Step p.base (e.snapshot t) act t (.present l) flow (.present out) ∧
            f = { base := flow } ∧ next = .suspended out r
      | .convict .. =>
          ∃ flow out, Step p.base (e.snapshot t) act t (.present { l with frozen := true }) flow out ∧
            f = { base := flow } ∧ next = .ordinary out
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
      ∃ live, s = .suspended live r ∧ live.sn < r.sn ∧ e.jointBy t live r = true ∧
        f = { base := { bIn := p.base.B, hunter := p.base.premium live who } } ∧
        next = .ordinary (.present (live.rotated p.base r.sn)) := by
  cases s with
  | suspended live rot =>
    simp [stepFn, guard, keep_result, SEnv.jointBy]
    split <;> simp [failure] <;> (try split) <;> grind
  | _ => simp [stepFn]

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
  sorry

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
  | .ordinary .absent => n = 0
  | .ordinary (.present live) => n ≤ live.sn
  | .ordinary _ => True
  | .claimed live claim => n ≤ live.sn ∧ backed e live claim.rotation ∧ claim.stake = p.stake
  | .suspended live rot => n ≤ live.sn ∧ backed e live rot

private theorem valid_step {n : Seq} (v : valid p e n s)
    (ok : stepFn p e a t s = some (f, next)) :
    valid p e n next := by
  sorry

private theorem valid_replay {n : Seq} {h : History} (v : valid p e n s)
    (done : replay p e t s h = some next) : valid p e n next := by
  induction h generalizing t s with
  | nil => simp [replay] at done; subst next; exact v
  | cons pair _ ih =>
    obtain ⟨_, _, _, step, tail⟩ := Inv.replay_cons_iff.mp done
    exact ih (valid_step v step) tail

private theorem valid_reachable (reach : Reachable p e s) : valid p e 0 s := by
  obtain ⟨_, done⟩ := reach
  exact valid_replay (s := .ordinary .absent) rfl done

/-- Given a reachable claim, when the checkpoint is read, then it still
holds the creation stake and B against a later, committed, signed rotation
(R18–R19). -/
theorem open_claim_backed (reach : Reachable p e (.claimed l c)) :
    l.frozen = false ∧ l.sn < c.rotation.sn ∧
    e.opensNext l.epoch l.sn c.rotation = true ∧
    e.signed c.rotation = true ∧ c.stake = p.stake ∧
    (SState.claimed l c).stakeHeld = p.stake ∧ (SState.claimed l c).bHeld p = p.base.B := by
  sorry

/-- Given a reachable suspension, when its output is read, then the event
is later, committed and signed, B and stake have left, and the original deposit
remains (R17). -/
theorem suspended_backed (reach : Reachable p e (.suspended l r)) :
    l.frozen = false ∧ l.sn < r.sn ∧
    e.opensNext l.epoch l.sn r = true ∧ e.signed r = true ∧
    (SState.suspended l r).stakeHeld = 0 ∧ (SState.suspended l r).bHeld p = 0 ∧
    (SState.suspended l r).held p = p.base.D + l.pool := by
  sorry

/-- Given any reachable output, when inspecting its stake, then only an
open claim holds it (R18). -/
theorem stake_iff_claim (reach : Reachable p e s) :
    (0 < s.stakeHeld ↔ ∃ live claim, s = .claimed live claim) ∧
      (s.stakeHeld = 0 ∨ s.stakeHeld = p.stake) := by
  cases s with
  | claimed live claim =>
    have stake := (valid_reachable reach).2.2
    simp [SState.stakeHeld, stake, Nat.lt_of_lt_of_le p.htreasury p.hcovered]
  | _ => simp [SState.stakeHeld]

/-- Given the claimed event's receipts, when any party submits them before
settlement, even after maturity, then it advances and takes what the treasury does not (R19). -/
theorem refuter_wins (reach : Reachable p e (.claimed l c))
    (joint : e.jointBy t l c.rotation = true) (payee : Addr) :
    stepFn p e (.refute c.rotation payee) t (.claimed l c) =
      some ({ base := { hunter := p.base.premium l payee }, stakeOut := some (payee, p.stake - p.treasuryAmount),
              donation := p.treasuryAmount },
            .ordinary (.present (l.rotated p.base c.rotation.sn))) := by
  sorry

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
  sorry

/-- Given a claim, when the first rotation of an advance succeeds, then
it refutes this very rotation and splits the stake with the rotator (R12, R19). -/
theorem advance_refutes {target : Seq} {op : BondOp}
    (ok : stepFn p e (.base (.rotate target op who)) t (.claimed l c) = some (f, next)) :
    target = c.rotation.sn ∧ e.jointBy t l c.rotation = true ∧
    f.stakeOut = some (who, c.stake - p.treasuryAmount) ∧ f.donation = p.treasuryAmount ∧
    next.checkpoint.sn? = some target ∧ next.stakeHeld = 0 := by
  sorry

/-- Given a claim, when it is resolved by a refutation of the claimed rotation
or an advance to it, then no later history can settle it, even after another
claim (R19). The earlier refutation is not one of those two: after it the
claimed rotation can be claimed again, with a new stake
(`Witnesses.earlier_refuted_rotation_can_be_claimed_again`). -/
theorem refuted_claim_never_settles {rest : History} {out : SState}
    (how : a = .refute c.rotation who ∨ ∃ op, a = .base (.rotate c.rotation.sn op who))
    (ok : stepFn p e a t (.claimed l c) = some (f, next))
    (later : replay p e t next rest = some out) :
    (∀ live, out ≠ .suspended live c.rotation) ∧
    (∀ live claim, out = .claimed live claim → c.rotation.sn < claim.rotation.sn) := by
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
    stepFn p e .settle t (.claimed l c) =
      some ({ base := { hunter := some { addr := c.suspender, b := p.base.B } },
              stakeOut := some (c.suspender, c.stake) }, .suspended l c.rotation) := by
  exact Inv.settle_iff.mpr ⟨l, c, rfl, mature, rfl, rfl⟩

private theorem enters_suspension
    (ok : stepFn p e a t s = some (f, .suspended l r)) :
    (∃ live, s = .suspended live r) ∨
    (∃ claim, s = .claimed l claim ∧ a = .settle ∧ claim.rotation = r ∧
      claim.openedAt + p.window ≤ t) := by
  sorry

private theorem settlement_prefix {h : History}
    (done : replay p e t s h = some (.suspended l r)) :
    (∃ live, s = .suspended live r) ∨
    ∃ before after slot live claim,
      h = before ++ (slot, SAction.settle) :: after ∧
      replay p e t s before = some (.claimed live claim) ∧
      claim.rotation = r ∧ claim.openedAt + p.window ≤ slot ∧
      replay p e slot (.suspended live r) after = some (.suspended l r) := by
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
    (done : replay p e 0 (.ordinary .absent) h = some (.suspended l r)) :
    ∃ before after slot live claim,
      h = before ++ (slot, SAction.settle) :: after ∧
      replay p e 0 (.ordinary .absent) before = some (.claimed live claim) ∧
      claim.rotation = r ∧ claim.openedAt + p.window ≤ slot ∧
      replay p e slot (.suspended live r) after = some (.suspended l r) := by
  exact (settlement_prefix done).resolve_left (by simp)

/-- Given an ordinary checkpoint, when a later history reaches a suspension,
then someone opened a new claim, with a new stake, and settled it. -/
theorem suspension_from_ordinary_needs_a_new_claim {st : State} {h : History}
    (done : replay p e t (.ordinary st) h = some (.suspended l r)) :
    (∃ slot rotation suspender, (slot, SAction.suspend rotation suspender) ∈ h) ∧
      ∃ slot, (slot, SAction.settle) ∈ h := by
  sorry

/-- Given a suspension, when anyone brings the late receipts, then the
checkpoint follows the rotation, with B restored and no second payout. -/
theorem late_receipts_lift (reach : Reachable p e (.suspended l r))
    (joint : e.jointBy t l r = true) (payee : Addr) :
    stepFn p e (.lift r payee) t (.suspended l r) =
      some ({ base := { bIn := p.base.B, hunter := p.base.premium l payee } },
            .ordinary (.present (l.rotated p.base r.sn))) := by
  exact Inv.lift_iff.mpr ⟨l, rfl, (valid_reachable reach).2.2.1, joint, rfl, rfl⟩

/-- Given any output, when consumers read, then the ordinary gates still
apply. A claim blocks keys immediately and settlement blocks both uses. -/
theorem consumers_iff (params : SParams) (now : Slot) (st : SState) :
    (consumableKeys params now st = true ↔
      ∃ base, st = .ordinary base ∧ consumableState params.base now base) ∧
    (consumableAnchors params now st = true ↔
      consumableState params.base now st.checkpoint ∧
      ¬ ∃ live rot, st = .suspended live rot) := by
  cases st <;> simp [consumableKeys, consumableAnchors, SState.checkpoint, consumableStateB_iff]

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

/-- Given a reachable spend, when it succeeds, then all locked and paid
value balances, including any premium, B, deposit, stake and pool (R17–R18). -/
theorem value_conserved (reach : Reachable p e s)
    (ok : stepFn p e a t s = some (f, next)) :
    s.held p + f.funded = next.held p + f.paid := by
  sorry

/-- Given a claim, when a duplicity conviction is presented, then it is
accepted exactly when the same live checkpoint accepts it with no claim, pays
everything that conviction pays and the claim's stake to the suspender. Its
result is that conviction's result: no claim and no stake held. -/
theorem conviction_during_claim_returns_stake {commitment : Commitment} :
    stepFn p e (.base (.convict who commitment)) t (.claimed l c) =
      (stepFn p e (.base (.convict who commitment)) t (.ordinary (.present l))).map
        (fun (flow, out) => ({ flow with stakeOut := some (c.suspender, c.stake) }, out)) := by
  simp only [stepFn]
  cases Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t (.present l) <;> rfl

/-- Given a checkpoint that accepts a duplicity conviction, when a claim is
open on it, then it still accepts that conviction. A claim shields nothing. -/
theorem claim_never_shields_duplicity {commitment : Commitment}
    (enabled : (stepFn p e (.base (.convict who commitment)) t
      (.ordinary (.present l))).isSome = true) :
    (stepFn p e (.base (.convict who commitment)) t (.claimed l c)).isSome = true := by
  rw [conviction_during_claim_returns_stake, Option.isSome_map]
  exact enabled

/-- Given a reachable claim, when any spend of it succeeds, then either the
same claim stays and no stake moves, or the whole stake leaves in that spend:
split between a refuting or advancing party and the treasury, to the suspender
at settlement, or to the suspender at conviction. A refutation by an earlier
rotation splits it as the other two refutations do. -/
theorem stake_never_lost_silently (reach : Reachable p e (.claimed l c))
    (ok : stepFn p e a t (.claimed l c) = some (f, next)) :
    f.stakeIn = 0 ∧
    ((∃ live, next = .claimed live c ∧ f.stakeOut = none ∧ f.donation = 0) ∨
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
  sorry

/-- Given a reachable claim, when a spend refutes it, by the claimed rotation,
by an advance to it or by an earlier rotation, then the treasury amount, which
is more than nothing, is donated to the registry's treasury and the refuter
gets exactly the rest of the stake. -/
theorem refuted_stake_split (reach : Reachable p e (.claimed l c))
    (how : a = .refute c.rotation who ∨ (∃ op, a = .base (.rotate c.rotation.sn op who)) ∨
      (∃ earlier : Rotation, a = .refuteEarlier earlier who))
    (ok : stepFn p e a t (.claimed l c) = some (f, next)) :
    f.donation = p.treasuryAmount ∧ 0 < f.donation ∧
    f.stakeOut = some (who, p.stake - p.treasuryAmount) ∧
    p.stake - p.treasuryAmount + f.donation = p.stake ∧
    ∀ w : Singular.World, (f.donate w).treasury = w.treasury + p.treasuryAmount := by
  sorry

/-- Given a reachable claim, when the claimant refutes it or advances past it,
then everything that spend pays the claimant's address is what the same
rotation pays it with no claim open, plus the stake less the treasury amount.
Having locked the stake, it ends worse off than never claiming by exactly the
treasury amount. -/
theorem self_refutation_costs {op : BondOp} (reach : Reachable p e (.claimed l c))
    (how : a = .refute c.rotation c.suspender ∧ op = .keep ∨
      a = .base (.rotate c.rotation.sn op c.suspender))
    (ok : stepFn p e a t (.claimed l c) = some (f, next)) :
    ∃ plain out,
      stepFn p e (.base (.rotate c.rotation.sn op c.suspender)) t (.ordinary (.present l)) =
        some (plain, out) ∧
      f.receivedBy c.suspender = plain.receivedBy c.suspender + (p.stake - p.treasuryAmount) ∧
      plain.receivedBy c.suspender + c.stake =
        f.receivedBy c.suspender + p.treasuryAmount ∧
      0 < p.treasuryAmount := by
  sorry

/-- Given a reachable claim, when the claimant refutes its own claim with an
earlier rotation, then it ends worse off than advancing by that rotation with
no claim open by exactly the treasury amount. -/
theorem earlier_self_refutation_costs (reach : Reachable p e (.claimed l c))
    (ok : stepFn p e (.refuteEarlier r c.suspender) t (.claimed l c) = some (f, next)) :
    ∃ plain out,
      stepFn p e (.base (.rotate r.sn .keep c.suspender)) t (.ordinary (.present l)) =
        some (plain, out) ∧
      f.receivedBy c.suspender = plain.receivedBy c.suspender + (p.stake - p.treasuryAmount) ∧
      plain.receivedBy c.suspender + c.stake =
        f.receivedBy c.suspender + p.treasuryAmount ∧
      0 < p.treasuryAmount := by
  sorry

/-- Given a suspension action, when it succeeds, then the checkpoint stays
live and neither the deposit nor its refund destination changes (R16–R17). -/
theorem suspension_is_not_conviction
    (kind : match a with | .base _ => False | _ => True)
    (ok : stepFn p e a t s = some (f, next)) :
    ∃ old new, s.checkpoint = .present old ∧ next.checkpoint = .present new ∧
      old.refundTo = new.refundTo ∧ f.base.dregIn = 0 ∧ f.base.convictor = none ∧
      f.base.refund = none ∧ Payment?.dreg f.base.hunter = 0 := by
  sorry

/-! ## Two rotations at different sequence numbers are never duplicity

An earlier rotation and the claimed one are not a duplicity: a conviction needs
one sequence number, so the conviction path cannot do what the earlier
refutation does. -/

/-- Given an accepted context and a rival, when duplicity holds at a position,
then the accepted and the rival rotation have the same sequence number. -/
theorem duplicity_needs_one_sequence_number {epoch sn : Nat} {context : Context}
    {rival : SignedEvent} (dup : duplicityAt epoch sn context rival = true) :
    context.accepted.event.sn = rival.event.sn := by
  sorry

/-- Given any two signed rotations of different sequence numbers, when the
two-event definition is asked about them at any position, then they are not
duplicity. -/
theorem different_sequence_numbers_are_not_duplicity {context : Context} {rival : SignedEvent}
    (apart : context.accepted.event.sn ≠ rival.event.sn) :
    duplicity context rival = false ∧ ∀ epoch sn, duplicityAt epoch sn context rival = false := by
  sorry

/-- Given a checkpoint conviction read, when it accepts a rival at a position,
then the rival is at that sequence number. -/
theorem conviction_accepts_only_the_tips_sequence_number {env : Env} {epoch sn : Nat}
    (accepts : env.acceptsRival epoch sn = true) :
    ∀ comparison, env.comparison epoch sn = some comparison → comparison.rival.event.sn = sn := by
  sorry

/-- Given a live checkpoint and every rival its environment offers being at
another sequence number, when anyone convicts it, from the ordinary, the
claimed or the suspended state, then the spend is refused. -/
theorem conviction_refuses_another_sequence_number {commitment : Commitment}
    (other : ∀ comparison, e.env.comparison l.epoch l.sn = some comparison →
      comparison.rival.event.sn ≠ l.sn) :
    stepFn p e (.base (.convict who commitment)) t (.ordinary (.present l)) = none ∧
    stepFn p e (.base (.convict who commitment)) t (.claimed l c) = none ∧
    stepFn p e (.base (.convict who commitment)) t (.suspended l r) = none := by
  sorry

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
    stepFn p e (.refuteEarlier r who) t (.claimed l c) = none := by
  sorry

/-- Given any claim, when the earlier refutation presents a rotation at or
below the tip, or at or above the claimed sequence number, then it is
refused. -/
theorem refuteEarlier_refuses_outside_the_interval
    (outside : r.sn ≤ l.sn ∨ c.rotation.sn ≤ r.sn) :
    stepFn p e (.refuteEarlier r who) t (.claimed l c) = none := by
  sorry

/-- Given a successful earlier refutation, when the same rotation is submitted
to the same checkpoint with no claim open, then the ordinary advance accepts it
with the same successor and the same premium. The earlier refutation can use
such a rotation to close a claim; it moves the checkpoint no further than an
advance already can. -/
theorem earlier_refutation_is_an_ordinary_advance
    (ok : stepFn p e (.refuteEarlier r who) t (.claimed l c) = some (f, next)) :
    stepFn p e (.base (.rotate r.sn .keep who)) t (.ordinary (.present l)) =
      some ({ base := f.base }, next) := by
  sorry

/-- Given a successful earlier refutation, then the earlier rotation had its
joint receipts. A rotation without them refutes nothing. -/
theorem earlier_refutation_needs_joint_receipts
    (ok : stepFn p e (.refuteEarlier r who) t (.claimed l c) = some (f, next)) :
    e.jointBy t l r = true := by
  sorry

#print axioms Inv.ordinary_iff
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
#print axioms suspension_from_ordinary_needs_a_new_claim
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
