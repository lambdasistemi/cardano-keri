import CardanoKeri.CheckpointEarlierRefutationGoals
import CardanoKeri.CheckpointSuspensionScenarios

/-! # Exploration witnesses

One identifier, registered by the controller at address 6 with a pool of 2.
Its log is: tip (sn 0), interaction (sn 1), R1 (sn 2), interaction (sn 3),
R2 (sn 4). R1 commits again the next keys the tip committed, so R2 is signed
by the keys the checkpoint expects. R1 has its joint receipts from slot 1;
R2 never has any. The model has no interaction events: they are the gaps in
the sequence numbers. The controller is also the claimant, at address 6. A
stranger at address 2 refutes. The release values are those of
`CheckpointSuspensionScenarios`: bond 5, window 3, stake 11 of which 7 go to
the treasury. -/
namespace CardanoKeri.Checkpoint.EarlierRefutation.Witnesses
open Checkpoint Checkpoint.Suspension Duplicity
open Checkpoint.Suspension.Scenarios (p first second healthy tip moved booked conviction)

/-- The key-reuse log as the model reads it. `follows` states the truth of the
log: from the tip only R1 follows, from R1 only R2. -/
def reuse : SEnv :=
  { env := healthy.read.env
    follows := fun epoch sn r =>
      (epoch == 0 && sn == 0 && r == first) || (epoch == 1 && sn == 2 && r == second)
    opensNext := fun epoch sn r =>
      (epoch == 0 && sn == 0 && (r == first || r == second)) ||
        (epoch == 1 && sn == 2 && r == second)
    signed := fun r => r == first || r == second
    confirmation := fun epoch sn target =>
      if epoch == 0 && sn == 0 && target == 2 then some (20, 1) else none }

/-- The same log when R1 never gets its quorum. -/
def unconfirmed : SEnv := { reuse with confirmation := fun _ _ _ => none }

/-- A fixture environment whose advance attestation covers the given
`(epoch, sn, target)` rows. -/
def rotationEnv (rows : List (Nat × Nat × Nat)) : Env :=
  TraceWire.EnvTable.toEnv
    { rotationTo := rows
      depositAuthorized := []
      quorum := [0, 1]
      duplicityAt := [] }

/-- The claim the controller opens on R2 at slot 2. -/
def bet : Claim := ⟨6, second, 2, 11⟩

def attack : Suspension.History := booked ++ [(2, .suspend second 6)]

/-- The controller's claim in the variant machine. -/
def opened : History :=
  [(0, .accepted (.base (.register 6 2))), (2, .accepted (.suspend second 6))]

def refutedFlow (payee : Addr) : SFlow :=
  ⟨{ hunter := some { addr := payee, pool := 2 } }, 0, some (payee, 4), 7⟩

def settledFlow : SFlow :=
  { base := { hunter := some { addr := 6, b := 5 } }, stakeOut := some (6, 11) }

/-! ## 2. The attack -/

/-- Given the model that knows the log, when the controller claims R2 over the
tip, then it is refused: R2 does not follow the tip. -/
theorem follows_refuses_the_reused_claim :
    Suspension.stepFn p reuse (.suspend second 6) 2 (.ordinary (.present tip)) = none := by
  decide

/-- Given the chain-side check, when the controller claims R2, then the claim
opens, and R1 is jointly confirmed and available. -/
theorem chain_side_admits_the_reused_claim :
    Suspension.replay p (chainSide reuse) 0 (.ordinary .absent) attack =
      some (.claimed tip bet) ∧ (chainSide reuse).jointBy 2 tip first = true := by
  decide

/-- Given that claim, when anyone presents any rotation to refute, at any slot,
then it is refused. -/
theorem chain_side_claim_cannot_be_refuted (r : Rotation) (payee : Addr) (t : Slot) :
    Suspension.stepFn p (chainSide reuse) (.refute r payee) t (.claimed tip bet) = none := by
  have no : (chainSide reuse).names tip second = false := by decide
  by_cases same : r = second
  · simp [Suspension.stepFn, bet, Suspension.advance, same, no, guard]
  · simp [Suspension.stepFn, bet, same]

/-- Given that claim, when anyone advances to any sequence number with any bond
option, at any slot, then it is refused. -/
theorem chain_side_claim_cannot_be_advanced (target : Seq) (op : BondOp) (payee : Addr)
    (t : Slot) :
    Suspension.stepFn p (chainSide reuse) (.base (.rotate target op payee)) t
      (.claimed tip bet) = none := by
  have no : (chainSide reuse).names tip second = false := by decide
  simp [Suspension.stepFn, bet, Suspension.advance, no, guard]

/-- Given that claim, when the window has passed, then settlement pays the
freeze bond and the stake to the controller and suspends the checkpoint. -/
theorem chain_side_reused_claim_settles (t : Slot) (mature : 5 ≤ t) :
    Suspension.stepFn p (chainSide reuse) .settle t (.claimed tip bet) =
      some (settledFlow, .suspended tip second) := by
  exact Suspension.settlement_enabled (show bet.openedAt + p.window ≤ t from mature)

/-! ## 1. R1 and R2 are not duplicity -/

/-- R2 presented as a rival against the checkpoint of the given position. -/
def r2Comparison (epoch sn : Nat) : CheckpointConviction.Comparison :=
  { CheckpointConviction.Fixtures.comparison 0 epoch sn with
    rival := writerFixture 0 4 .rotation }

/-- The story's environment with the offered conviction rival replaced. -/
def rivalEnv (offered : Epoch → Seq → CheckpointConviction.Comparison) : SEnv :=
  { reuse with env := { reuse.env with
      presentedSpend := fun epoch sn => some ⟨⟨105, 0⟩, offered epoch sn⟩ } }

def r2Rival : SEnv := rivalEnv r2Comparison

/-- The same environment offering a sibling at the checkpoint's own sequence
number. -/
def siblingRival : SEnv :=
  rivalEnv fun epoch sn => CheckpointConviction.Fixtures.comparison 0 epoch sn

def r2Commitment (epoch sn : Nat) : Commitment :=
  { conviction with keyState := ⟨epoch, sn⟩, evidence := writerFixture 0 4 .rotation }

/-- The checkpoint that has advanced to R1. -/
def atR1 : Live := moved

/-- Given a checkpoint advanced to R1, or still at the stale tip, when R2 is
presented as its rival, then the conviction is refused from the ordinary and
from the claimed state. The control shows the same environment, offering a
sibling at R1's own sequence number instead, is accepted. -/
theorem r2_is_no_rival :
    Suspension.stepFn p r2Rival (.base (.convict 7 (r2Commitment 1 2))) 5
      (.ordinary (.present atR1)) = none ∧
    Suspension.stepFn p r2Rival (.base (.convict 7 (r2Commitment 0 0))) 5
      (.ordinary (.present tip)) = none ∧
    Suspension.stepFn p r2Rival (.base (.convict 7 (r2Commitment 0 0))) 5
      (.claimed tip bet) = none ∧
    (Suspension.stepFn p siblingRival (.base (.convict 7 conviction)) 5
      (.ordinary (.present atR1))).isSome = true := by
  decide

/-! ## 3a. The rule refutes the reused claim -/

/-- Given the open claim on R2 under the chain-side check, when anyone presents
R1 as an earlier rotation, at any slot from 1 on, then it advances to R1, pays
the refuter the premium and the rest of the stake, and donates the treasury
amount. -/
theorem reused_claim_refuted_by_r1 (payee : Addr) (t : Slot) (confirmed : 1 ≤ t) :
    stepFn p (chainSide reuse) (.refuteEarlier first payee) t (.claimed tip bet) =
      some (refutedFlow payee, .ordinary (.present moved)) := by
  have read : (chainSide reuse).jointBy 1 tip first = true := by decide
  exact refuteEarlier_iff.mpr ⟨tip, bet, rfl, by decide, by decide, by decide, by decide,
    Suspension.jointBy_monotone read confirmed, rfl, rfl⟩

/-- Given that refutation by a stranger, then the claimant receives nothing of
the stake: the stranger takes 4 of 11 with the premium, the treasury takes 7. -/
theorem refuted_claimant_loses_the_stake (payee : Addr) (stranger : payee ≠ 6) :
    (refutedFlow payee).receivedBy 6 = 0 ∧ (refutedFlow payee).receivedBy payee = 6 ∧
      (refutedFlow payee).donation = 7 := by
  refine ⟨?_, ?_, rfl⟩
  · simp [SFlow.receivedBy, refutedFlow, paymentTo, stranger]
  · simp [SFlow.receivedBy, refutedFlow, paymentTo, paymentValue, Payment?.dreg, Payment?.b,
      Payment?.pool]

/-- Given the refuted claim, when anyone submits settlement at any later slot,
then it is refused. -/
theorem refuted_reused_claim_cannot_settle (t : Slot) :
    replay p (chainSide reuse) 0 (.ordinary .absent)
        (opened ++ [(3, .refuteEarlier first 2)]) = some (.ordinary (.present moved)) ∧
    stepFn p (chainSide reuse) (.accepted .settle) t (.ordinary (.present moved)) = none := by
  exact ⟨by decide, by simp [stepFn, Suspension.stepFn]⟩

/-! ## 3c. Accepted guarantees the new action changes -/

/-- The accepted `stake_never_lost_silently` names every way a stake leaves an
open claim. With the new action that list is incomplete: this reachable claim
spends the stake in none of the listed ways. -/
theorem accepted_exit_list_is_incomplete :
    ∃ (a : XAction) (t : Slot) (f : SFlow) (next : SState),
      Reachable p (chainSide reuse) (.claimed tip bet) ∧
      stepFn p (chainSide reuse) a t (.claimed tip bet) = some (f, next) ∧
      ¬ (f.stakeIn = 0 ∧
        ((∃ live, next = .claimed live bet ∧ f.stakeOut = none ∧ f.donation = 0) ∨
         (next.stakeHeld = 0 ∧ bet.stake = p.stake ∧
           ((∃ payee, (a = .accepted (.refute bet.rotation payee) ∨
                 ∃ op, a = .accepted (.base (.rotate bet.rotation.sn op payee))) ∧
               f.donation = p.treasuryAmount ∧
               f.stakeOut = some (payee, bet.stake - f.donation) ∧
               bet.stake - f.donation + f.donation = bet.stake) ∨
            (a = .accepted .settle ∧ f.stakeOut = some (bet.suspender, bet.stake) ∧
              f.donation = 0) ∨
            (∃ payee commitment, a = .accepted (.base (.convict payee commitment)) ∧
              f.stakeOut = some (bet.suspender, bet.stake) ∧ f.donation = 0))))) := by
  refine ⟨.refuteEarlier first 2, 3, refutedFlow 2, .ordinary (.present moved),
    ⟨opened, by decide⟩, reused_claim_refuted_by_r1 2 3 (by decide), ?_⟩
  rintro ⟨_, ⟨_, claimed, _⟩ | ⟨_, _, ⟨_, how, _⟩ | ⟨settle, _⟩ | ⟨_, _, convict, _⟩⟩⟩
  · cases claimed
  · rcases how with refute | ⟨_, advance⟩
    · cases refute
    · cases advance
  · cases settle
  · cases convict

/-- The accepted guarantee that a refuted rotation never settles does not
extend to the new action. After R1 refutes the claim on R2, R2 does follow R1,
opens the same next keys and has no receipts: a new claim over it, with a new
stake, opens and settles. The suspension that results is true in effect, since
R2 lacks its quorum. It holds with or without the chain-side reading. -/
theorem earlier_refuted_rotation_can_be_claimed_again :
    replay p (chainSide reuse) 0 (.ordinary .absent)
        (opened ++ [(3, .refuteEarlier first 2), (4, .accepted (.suspend second 6)),
          (7, .accepted .settle)]) = some (.suspended moved second) ∧
    Suspension.stepFn p reuse (.suspend second 6) 4 (.ordinary (.present moved)) =
      some ({ stakeIn := 11 }, .claimed moved ⟨6, second, 4, 11⟩) := by
  exact ⟨by decide, by decide⟩

/-! ## 3b. The premises of soundness are satisfiable -/

def reuseLog : EventHistory :=
  .rotation (.rotation (.inception (writerFixture 0 0 .inception) [])
    (writerFixture 0 2 .rotation)) (writerFixture 0 4 .rotation)

/-- Given the log of the story, when the claim is on R1, then the single-log
premise holds, R1 is the first establishment event after the tip, and the claim
is reachable. -/
theorem soundness_premises_are_satisfiable :
    SingleLog reuse tip reuseLog ∧ FirstAfter reuseLog tip.sn first.sn ∧
    Suspension.replay p reuse 0 (.ordinary .absent) (booked ++ [(2, .suspend first 4)]) =
      some (.claimed tip ⟨4, first, 2, 11⟩) := by
  have positions : establishmentSns reuseLog = [4, 2, 0] := by decide
  refine ⟨fun t r joint => ?_, ?_, by decide⟩
  · obtain ⟨_, _, row, _⟩ := Suspension.jointBy_iff.mp joint
    have target : r.sn = 2 := by
      simp [reuse, tip] at row
      exact row.1
    simp [positions, target]
  · refine ⟨by simp [positions, first], by decide, fun s member above => ?_⟩
    rw [positions] at member
    simp [tip, first] at member above ⊢
    rcases member with rfl | rfl | rfl
    · exact Nat.le_of_lt (by decide)
    · exact Nat.le_refl _
    · exact absurd above (by decide)

/-! ## 3d. What the rule leaves open -/

/-- A rotation at sequence number 1, forked from the tip: it conflicts with the
log's interaction event there. It opens the committed next keys, is signed and
has receipts from a colluding quorum. -/
def forked : Rotation := ⟨1, 10⟩

def fork : SEnv :=
  { env := rotationEnv [(0, 0, 1)]
    follows := fun epoch sn r => epoch == 0 && sn == 0 && r == first
    opensNext := fun epoch sn r => epoch == 0 && sn == 0 && (r == first || r == forked)
    signed := fun r => r == first || r == forked
    confirmation := fun epoch sn target =>
      if epoch == 0 && sn == 0 && target == 1 then some (10, 1) else none }

def honestClaim : Claim := ⟨4, first, 2, 11⟩

/-- Given an honest claim on the first following rotation, when a colluding
quorum receipts a fork at a lower sequence number, then the earlier refutation
takes the honest claimant's stake, where the accepted machine refuses both a
refutation and an advance. The same fork advances the unclaimed checkpoint
today. -/
theorem colluding_fork_refutes_an_honest_claim :
    Suspension.replay p fork 0 (.ordinary .absent) (booked ++ [(2, .suspend first 4)]) =
      some (.claimed tip honestClaim) ∧
    Suspension.stepFn p fork (.refute forked 2) 3 (.claimed tip honestClaim) = none ∧
    Suspension.stepFn p fork (.base (.rotate 1 .keep 2)) 3 (.claimed tip honestClaim) = none ∧
    (stepFn p fork (.refuteEarlier forked 2) 3 (.claimed tip honestClaim)).isSome = true ∧
    (Suspension.stepFn p fork (.base (.rotate 1 .keep 2)) 3
      (.ordinary (.present tip))).isSome = true := by
  exact ⟨by decide, by decide, by decide, by decide, by decide⟩

/-- Given R1 without its quorum, when the controller claims R2, then R1 refutes
nothing at any slot and the claim settles. The suspension is true in effect:
the authentic next rotation, R1, lacks its quorum. -/
theorem unconfirmed_r1_lets_the_reused_claim_settle (t : Slot) (payee : Addr) :
    Suspension.replay p (chainSide unconfirmed) 0 (.ordinary .absent) attack =
      some (.claimed tip bet) ∧
    stepFn p (chainSide unconfirmed) (.refuteEarlier first payee) t (.claimed tip bet) = none ∧
    Suspension.stepFn p (chainSide unconfirmed) .settle 5 (.claimed tip bet) =
      some (settledFlow, .suspended tip second) := by
  have no : (chainSide unconfirmed).names tip first = false := by decide
  exact ⟨by decide, by simp [stepFn, bet, refuteEarlier, no, guard], by decide⟩

/-- Given the claim on R2 settled before anyone used R1, when anyone brings R1,
by the new action, by lifting or by advancing, or tries to lift with R2, then
each is refused at every slot: the rule covers only the claim window, and R2
never gets the receipts its lift needs. -/
theorem settled_reused_claim_is_not_lifted_by_r1 (t : Slot) (payee : Addr) (op : BondOp) :
    stepFn p (chainSide reuse) (.refuteEarlier first payee) t (.suspended tip second) = none ∧
    stepFn p (chainSide reuse) (.accepted (.lift first payee)) t (.suspended tip second) = none ∧
    stepFn p (chainSide reuse) (.accepted (.base (.rotate 2 op payee))) t
      (.suspended tip second) = none ∧
    stepFn p (chainSide reuse) (.accepted (.lift second payee)) t (.suspended tip second) =
      none := by
  have no : (chainSide reuse).names tip second = false := by decide
  have other : (first == second) = false := by decide
  exact ⟨by simp [stepFn], by simp [stepFn, Suspension.stepFn, other, guard],
    by simp [stepFn, Suspension.stepFn],
    by simp [stepFn, Suspension.stepFn, no, guard]⟩

/-! ## One witness per guard of the new action -/

/-- A sibling of the claimed rotation: its sequence number, another digest,
receipted, committed and signed. -/
def sibling : Rotation := ⟨2, 21⟩

def evidence (confirmedDigest target : Nat) (firstSlot : Slot) (opens signs : Bool) : SEnv :=
  { env := rotationEnv [(0, 0, 1), (0, 0, 2), (0, 0, 4)]
    follows := fun _ _ _ => true
    opensNext := fun _ _ r => r == second || opens
    signed := fun r => r == second || signs
    confirmation := fun epoch sn t =>
      if epoch == 0 && sn == 0 && t == target then some (confirmedDigest, firstSlot) else none }

/-- The claim on R2 of the guard witnesses, and the earlier refutation over it. -/
def present (e : SEnv) (r : Rotation) (t : Slot) : Option (SFlow × SState) :=
  stepFn p e (.refuteEarlier r 2) t (.claimed tip bet)

/-- Given a confirmed, committed, signed rotation at sequence number 1, then
the claim is refuted; the control for every refusal below. -/
theorem guard_control :
    (present (evidence 10 1 1 true true) forked 3).isSome = true := by
  decide

/-- Given a rotation that does not open the committed next keys, then it is
refused. -/
theorem guard_commitment :
    present (evidence 10 1 1 false true) forked 3 = none := by
  decide

/-- Given an unsigned rotation, then it is refused. -/
theorem guard_signature :
    present (evidence 10 1 1 true false) forked 3 = none := by
  decide

/-- Given receipts over another event digest, then it is refused. -/
theorem guard_digest :
    present (evidence 11 1 1 true true) forked 3 = none := by
  decide

/-- Given receipts that arrive at slot 9, then it is refused at slot 8 and
accepted at slot 9. -/
theorem guard_receipt_time :
    present (evidence 10 1 9 true true) forked 8 = none ∧
    (present (evidence 10 1 9 true true) forked 9).isSome = true := by
  exact ⟨by decide, by decide⟩

/-- Given a claim on R1, when a sibling of R1 with receipts is presented as an
earlier rotation, then it is refused; likewise R2, later than the claimed
rotation. -/
theorem guard_upper_bound :
    stepFn p (evidence 21 2 1 true true) (.refuteEarlier sibling 2) 3
      (.claimed tip honestClaim) = none ∧
    stepFn p (evidence 40 4 1 true true) (.refuteEarlier second 2) 3
      (.claimed tip honestClaim) = none := by
  exact ⟨by decide, by decide⟩

/-- Given the refutation that succeeds, then the flow pays exactly the
presenter the premium and the rest of the stake, donates the treasury amount
and leaves an ordinary checkpoint at the earlier rotation. -/
theorem guard_payment :
    present (evidence 10 1 1 true true) forked 3 =
      some (refutedFlow 2, .ordinary (.present { moved with sn := 1 })) := by
  decide

#print axioms follows_refuses_the_reused_claim
#print axioms chain_side_admits_the_reused_claim
#print axioms chain_side_claim_cannot_be_refuted
#print axioms chain_side_claim_cannot_be_advanced
#print axioms chain_side_reused_claim_settles
#print axioms r2_is_no_rival
#print axioms reused_claim_refuted_by_r1
#print axioms refuted_claimant_loses_the_stake
#print axioms refuted_reused_claim_cannot_settle
#print axioms accepted_exit_list_is_incomplete
#print axioms earlier_refuted_rotation_can_be_claimed_again
#print axioms soundness_premises_are_satisfiable
#print axioms colluding_fork_refutes_an_honest_claim
#print axioms unconfirmed_r1_lets_the_reused_claim_settle
#print axioms settled_reused_claim_is_not_lifted_by_r1
#print axioms guard_control
#print axioms guard_commitment
#print axioms guard_signature
#print axioms guard_digest
#print axioms guard_receipt_time
#print axioms guard_upper_bound
#print axioms guard_payment

end CardanoKeri.Checkpoint.EarlierRefutation.Witnesses
