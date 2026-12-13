import CardanoKeri.CheckpointSuspension

/-! # Checkpoint suspension guarantees (#734)

Each equivalence specifies acceptance in both directions. Fix the given
inputs, submit the named spend and compare the entire flow and successor.
The local Step in the base cases includes all of Checkpoint's guards.
Histories start absent unless the statement supplies a prefix explicitly.
-/
namespace CardanoKeri.CheckpointSuspension
open Checkpoint

variable {p : SParams} {e : SEnv} {t u : Slot} {l : Live} {c : Claim}
  {s next : SState} {f : SFlow} {r : Rotation} {who : Addr} {a : SAction}

namespace Inv

/-- Given any ordinary state, when a base action is submitted, then precisely
the existing Step at this slot runs and no stake moves. -/
theorem ordinary_iff {st : State} {act : Action} :
    stepFn p e (.base act) t (.ordinary st) = some (f, next) ↔
      ∃ flow out, Step p.base (e.snapshot t) act t st flow out ∧
        f = { base := flow } ∧ next = .ordinary out := by
  sorry

/-- Given any state, when a party claims, then the live output must still
hold B and the following rotation must open the commitment and be signed.
There is no pool, receipt or controller participation condition (R11–R18). -/
theorem suspend_iff :
    stepFn p e (.suspend r who) t s = some (f, next) ↔
      ∃ live, s = .ordinary (.present live) ∧ live.frozen = false ∧ live.sn < r.sn ∧
        e.follows live.epoch live.sn r = true ∧ e.opensNext live.epoch live.sn r = true ∧
        e.signed r = true ∧ f = { stakeIn := p.stake } ∧
        next = .claimed live ⟨who, r, t, p.stake⟩ := by
  sorry

/-- Given a claim, when a base action is presented, then a rotation must
cover that event and pay the stake. Poison and top-up retain the claim.
Freeze cannot spend the reserved B (R12, R17, R18). -/
theorem claimed_base_iff {act : Action} (scope : inScope (.base act) (.claimed l c) = true) :
    stepFn p e (.base act) t (.claimed l c) = some (f, next) ↔
      ∃ flow out, Step p.base (e.snapshot t) act t (.present l) flow (.present out) ∧
        match act with
        | .rotate target _ payee =>
            target = c.rotation.sn ∧ e.names l c.rotation = true ∧
            f = ⟨flow, 0, some (payee, c.stake)⟩ ∧ next = .ordinary (.present out)
        | .topUp _ | .poison => f = { base := flow } ∧ next = .claimed out c
        | _ => False := by
  sorry

/-- Given any state, when receipts are presented to refute, then only the
claimed event can advance, paying both the usual premium if funded and
the entire stake to the refuter, at any time before settlement (R12–R15). -/
theorem refute_iff :
    stepFn p e (.refute r who) t s = some (f, next) ↔
      ∃ live claim, s = .claimed live claim ∧ r = claim.rotation ∧ live.sn < r.sn ∧
        e.jointBy t live r = true ∧
        f = { base := { hunter := p.base.premium live who }, stakeOut := some (who, claim.stake) } ∧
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
  sorry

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
  sorry

/-- Given any state, when anyone lifts, then receipts for exactly the
settled rotation and a fresh B buy the ordinary advance. The claimant's
payout stays paid and no successor deposit signature is needed (R15–R17). -/
theorem lift_iff :
    stepFn p e (.lift r who) t s = some (f, next) ↔
      ∃ live, s = .suspended live r ∧ live.sn < r.sn ∧ e.jointBy t live r = true ∧
        f = { base := { bIn := p.base.B, hunter := p.base.premium live who } } ∧
        next = .ordinary (.present (live.rotated p.base r.sn)) := by
  sorry

/-- Given a trace prefix, when another spend precedes a suffix, then time
is ordered, that spend succeeds and replay continues at its output. -/
theorem replay_cons_iff {rest : History} :
    replay p e t s ((u, a) :: rest) = some next ↔
      t ≤ u ∧ inScope a s = true ∧ ∃ flow out,
        stepFn p e a u s = some (flow, out) ∧ replay p e u out rest = some next := by
  sorry

end Inv

/-- Given an event, when joint evidence is read, then both the attested
spend and that digest's receipts by the slot are necessary and sufficient. -/
theorem jointBy_iff :
    e.jointBy t l r = true ↔ e.env.rotationTo l.epoch l.sn r.sn = true ∧
      ∃ first, e.confirmation l.epoch l.sn r.sn = some (r.digest, first) ∧ first ≤ t := by
  sorry

/-- Given joint evidence, when time advances, then it remains usable (R15). -/
theorem jointBy_monotone (joint : e.jointBy t l r = true) (later : t ≤ u) :
    e.jointBy u l r = true := by
  sorry

/-- Given a reachable claim, when the checkpoint is read, then it still
holds the creation stake and B against the authentic next rotation (R18–R19). -/
theorem open_claim_backed (reach : Reachable p e (.claimed l c)) :
    l.frozen = false ∧ l.sn < c.rotation.sn ∧
    e.follows l.epoch l.sn c.rotation = true ∧ e.opensNext l.epoch l.sn c.rotation = true ∧
    e.signed c.rotation = true ∧ c.stake = p.stake ∧
    (SState.claimed l c).stakeHeld = p.stake ∧ (SState.claimed l c).bHeld p = p.base.B := by
  sorry

/-- Given a reachable suspension, when its output is read, then the event
is authentic, B and stake have left, and the original deposit remains (R17). -/
theorem suspended_backed (reach : Reachable p e (.suspended l r)) :
    l.frozen = false ∧ l.sn < r.sn ∧ e.follows l.epoch l.sn r = true ∧
    e.opensNext l.epoch l.sn r = true ∧ e.signed r = true ∧
    (SState.suspended l r).stakeHeld = 0 ∧ (SState.suspended l r).bHeld p = 0 ∧
    (SState.suspended l r).held p = p.base.D + l.pool := by
  sorry

/-- Given any reachable output, when inspecting its stake, then only an
open claim holds it (R18). -/
theorem stake_iff_claim (reach : Reachable p e s) :
    (0 < s.stakeHeld ↔ ∃ live claim, s = .claimed live claim) ∧
      (s.stakeHeld = 0 ∨ s.stakeHeld = p.stake) := by
  sorry

/-- Given the claimed event's receipts, when any party submits them before
settlement, even after maturity, then it advances and takes the stake (R19). -/
theorem refuter_wins (reach : Reachable p e (.claimed l c))
    (joint : e.jointBy t l c.rotation = true) (payee : Addr) :
    stepFn p e (.refute c.rotation payee) t (.claimed l c) =
      some ({ base := { hunter := p.base.premium l payee }, stakeOut := some (payee, p.stake) },
            .ordinary (.present (l.rotated p.base c.rotation.sn))) := by
  sorry

/-- Given a claim, when the first rotation of an advance succeeds, then
it refutes this very rotation and pays the rotator (R12, R19). -/
theorem advance_refutes {target : Seq} {op : BondOp}
    (ok : stepFn p e (.base (.rotate target op who)) t (.claimed l c) = some (f, next)) :
    target = c.rotation.sn ∧ e.jointBy t l c.rotation = true ∧
    f.stakeOut = some (who, c.stake) ∧ next.checkpoint.sn? = some target ∧
    next.stakeHeld = 0 := by
  sorry

/-- Given a claim, when it is resolved by a refutation or an advance,
then no later prefix can settle it, even after another claim (R19). -/
theorem refuted_claim_never_settles {rest : History} {out : SState}
    (how : a = .refute c.rotation who ∨ ∃ op, a = .base (.rotate c.rotation.sn op who))
    (ok : stepFn p e a t (.claimed l c) = some (f, next))
    (later : replay p e t next rest = some out) :
    (∀ live, out ≠ .suspended live c.rotation) ∧
    (∀ live claim, out = .claimed live claim → c.rotation.sn < claim.rotation.sn) := by
  sorry

/-- Given a still open claim, when the first eligible slot arrives or
passes, then settlement can pay even if nobody submitted available receipts. -/
theorem settlement_enabled (mature : c.openedAt + p.window ≤ t) :
    stepFn p e .settle t (.claimed l c) =
      some ({ base := { hunter := some { addr := c.suspender, b := p.base.B } },
              stakeOut := some (c.suspender, c.stake) }, .suspended l c.rotation) := by
  sorry

/-- Given an ordered history from registration, when suspension is observed,
then a real claim matured and settled on that history. Maintenance can follow. -/
theorem suspension_only_by_settlement {h : History}
    (done : replay p e 0 (.ordinary .absent) h = some (.suspended l r)) :
    ∃ before after slot live claim,
      h = before ++ (slot, SAction.settle) :: after ∧
      replay p e 0 (.ordinary .absent) before = some (.claimed live claim) ∧
      claim.rotation = r ∧ claim.openedAt + p.window ≤ slot ∧
      replay p e slot (.suspended live r) after = some (.suspended l r) := by
  sorry

/-- Given a suspension, when anyone brings the late receipts, then the
checkpoint follows the rotation, with B restored and no second payout. -/
theorem late_receipts_lift (reach : Reachable p e (.suspended l r))
    (joint : e.jointBy t l r = true) (payee : Addr) :
    stepFn p e (.lift r payee) t (.suspended l r) =
      some ({ base := { bIn := p.base.B, hunter := p.base.premium l payee } },
            .ordinary (.present (l.rotated p.base r.sn))) := by
  sorry

/-- Given any output, when consumers read, then the ordinary gates still
apply. A claim blocks keys immediately and settlement blocks both uses. -/
theorem consumers_iff (params : SParams) (now : Slot) (st : SState) :
    (consumableKeys params now st = true ↔
      ∃ base, st = .ordinary base ∧ consumableState params.base now base) ∧
    (consumableAnchors params now st = true ↔
      consumableState params.base now st.checkpoint ∧
      ¬ ∃ live rot, st = .suspended live rot) := by
  sorry

/-- Given a reachable spend, when it succeeds, then all locked and paid
value balances, including any premium, B, deposit, stake and pool (R17–R18). -/
theorem value_conserved (reach : Reachable p e s) (scope : inScope a s = true)
    (ok : stepFn p e a t s = some (f, next)) :
    s.held p + f.funded = next.held p + f.paid := by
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

#print axioms Inv.ordinary_iff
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
#print axioms consumers_iff
#print axioms value_conserved
#print axioms suspension_is_not_conviction

end CardanoKeri.CheckpointSuspension
