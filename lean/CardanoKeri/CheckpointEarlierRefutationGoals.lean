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
    Suspension.stepFn p e (.base (.convict who commitment)) t (.ordinary (.present l)) = none ∧
    Suspension.stepFn p e (.base (.convict who commitment)) t (.claimed l c) = none ∧
    Suspension.stepFn p e (.base (.convict who commitment)) t (.suspended l r) = none := by
  sorry

/-! ## 2. The chain-side claim check -/

/-- Given the chain-side reading, when a party claims, then the acceptance
conditions are the accepted ones without `follows`. -/
theorem chain_side_claim_iff :
    Suspension.stepFn p (chainSide e) (.suspend r who) t s = some (f, next) ↔
      ∃ live, s = .ordinary (.present live) ∧ live.frozen = false ∧ live.sn < r.sn ∧
        e.opensNext live.epoch live.sn r = true ∧ e.signed r = true ∧
        f = { stakeIn := p.stake } ∧ next = .claimed live ⟨who, r, t, p.stake⟩ := by
  sorry

/-! ## The new action -/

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

/-- Given an accepted action, when the variant runs it, then it is the
accepted step, on every state. -/
theorem accepted_step_unchanged {action : SAction} :
    stepFn p e (.accepted action) t s = Suspension.stepFn p e action t s := by
  sorry

/-- Given a state the accepted machine reaches, then the variant reaches it. -/
theorem accepted_reachable (reach : Suspension.Reachable p e s) : Reachable p e s := by
  sorry

/-- Given a trace prefix, when another spend precedes a suffix, then time is
ordered, that spend succeeds and replay continues at its output. -/
theorem replay_cons_iff {rest : History} :
    replay p e t s ((u, a) :: rest) = some next ↔
      t ≤ u ∧ ∃ flow out,
        stepFn p e a u s = some (flow, out) ∧ replay p e u out rest = some next := by
  sorry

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
  sorry

/-! ## 3. The bound -/

/-- Given any claim, when the earlier refutation presents a rotation at or
below the tip, or at or above the claimed sequence number, then it is
refused. -/
theorem refuteEarlier_refuses_outside_the_interval
    (outside : r.sn ≤ l.sn ∨ c.rotation.sn ≤ r.sn) :
    stepFn p e (.refuteEarlier r who) t (.claimed l c) = none := by
  sorry

/-! ## 3c. The accepted guarantees over histories with the new action -/

/-- Given a reachable claim, when the checkpoint is read, then it still holds
the creation stake and B against the authentic next rotation. -/
theorem open_claim_backed (reach : Reachable p e (.claimed l c)) :
    l.frozen = false ∧ l.sn < c.rotation.sn ∧
    e.follows l.epoch l.sn c.rotation = true ∧ e.opensNext l.epoch l.sn c.rotation = true ∧
    e.signed c.rotation = true ∧ c.stake = p.stake ∧
    (SState.claimed l c).stakeHeld = p.stake ∧ (SState.claimed l c).bHeld p = p.base.B := by
  sorry

/-- Given a reachable suspension, when its output is read, then the event is
authentic, B and stake have left, and the original deposit remains. -/
theorem suspended_backed (reach : Reachable p e (.suspended l r)) :
    l.frozen = false ∧ l.sn < r.sn ∧ e.follows l.epoch l.sn r = true ∧
    e.opensNext l.epoch l.sn r = true ∧ e.signed r = true ∧
    (SState.suspended l r).stakeHeld = 0 ∧ (SState.suspended l r).bHeld p = 0 ∧
    (SState.suspended l r).held p = p.base.D + l.pool := by
  sorry

/-- Given any reachable output, when inspecting its stake, then only an open
claim holds it. -/
theorem stake_iff_claim (reach : Reachable p e s) :
    (0 < s.stakeHeld ↔ ∃ live claim, s = .claimed live claim) ∧
      (s.stakeHeld = 0 ∨ s.stakeHeld = p.stake) := by
  sorry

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
  sorry

/-- Given an ordinary checkpoint, when a later history reaches a suspension,
then someone opened a new claim, with a new stake, and settled it. -/
theorem suspension_from_ordinary_needs_a_new_claim {st : State} {h : History}
    (done : replay p e t (.ordinary st) h = some (.suspended l r)) :
    (∃ slot rotation suspender, (slot, XAction.accepted (.suspend rotation suspender)) ∈ h) ∧
      ∃ slot, (slot, XAction.accepted .settle) ∈ h := by
  sorry

/-- Given an ordered history from registration, when suspension is observed,
then a real claim matured and settled on that history. -/
theorem suspension_only_by_settlement {h : History}
    (done : replay p e 0 (.ordinary .absent) h = some (.suspended l r)) :
    ∃ before after slot live claim,
      h = before ++ (slot, XAction.accepted .settle) :: after ∧
      replay p e 0 (.ordinary .absent) before = some (.claimed live claim) ∧
      claim.rotation = r ∧ claim.openedAt + p.window ≤ slot ∧
      replay p e slot (.suspended live r) after = some (.suspended l r) := by
  sorry

/-- Given a suspension, when anyone brings the late receipts, then the
checkpoint follows the rotation, with B restored and no second payout. -/
theorem late_receipts_lift (reach : Reachable p e (.suspended l r))
    (joint : e.jointBy t l r = true) (payee : Addr) :
    stepFn p e (.accepted (.lift r payee)) t (.suspended l r) =
      some ({ base := { bIn := p.base.B, hunter := p.base.premium l payee } },
            .ordinary (.present (l.rotated p.base r.sn))) := by
  sorry

/-- Given a reachable spend, when it succeeds, then all locked and paid value
balances. -/
theorem value_conserved (reach : Reachable p e s)
    (ok : stepFn p e a t s = some (f, next)) :
    s.held p + f.funded = next.held p + f.paid := by
  sorry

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
  sorry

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
  sorry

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
  sorry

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
  sorry

/-- Given a suspension action, including the new one, when it succeeds, then
the checkpoint stays live and neither the deposit nor its refund destination
changes. -/
theorem suspension_is_not_conviction
    (kind : match a with | .accepted (.base _) => False | _ => True)
    (ok : stepFn p e a t s = some (f, next)) :
    ∃ old new, s.checkpoint = .present old ∧ next.checkpoint = .present new ∧
      old.refundTo = new.refundTo ∧ f.base.dregIn = 0 ∧ f.base.convictor = none ∧
      f.base.refund = none ∧ Payment?.dreg f.base.hunter = 0 := by
  sorry

/-! ## 3d. What the rule leaves open -/

/-- Given a successful earlier refutation, when the same rotation is submitted
to the same checkpoint with no claim open, then the ordinary advance accepts it
with the same successor and the same premium. The new action lets a rotation
end a claim; it moves the checkpoint no further than an advance already can. -/
theorem earlier_refutation_is_an_ordinary_advance
    (ok : stepFn p e (.refuteEarlier r who) t (.claimed l c) = some (f, next)) :
    stepFn p e (.accepted (.base (.rotate r.sn .keep who))) t (.ordinary (.present l)) =
      some ({ base := f.base }, next) := by
  sorry

/-- Given a successful earlier refutation, then the earlier rotation had its
joint receipts. A rotation without them refutes nothing. -/
theorem earlier_refutation_needs_joint_receipts
    (ok : stepFn p e (.refuteEarlier r who) t (.claimed l c) = some (f, next)) :
    e.jointBy t l r = true := by
  sorry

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
