import CardanoKeri.CheckpointSuspensionGoals
import CardanoKeri.CheckpointSuspensionScenarios

/-! # Checkpoint suspension witnesses: reused next keys and a stolen next key

Two sets of stories. In both the identifier is registered by the controller at
address 6 with a pool of 2, a stranger at address 2 refutes, and the test values
are those of `CheckpointSuspensionScenarios`: bond 5, window 3, stake 11 of
which 7 go to the treasury. The model has no interaction events: they are the
gaps in the sequence numbers.

Reused next keys. The log is: tip (sn 0), interaction (sn 1), R1 (sn 2),
interaction (sn 3), R2 (sn 4). R1 commits again the next keys the tip committed,
so R2 is signed by the keys the checkpoint expects. R1 has its joint receipts
from slot 1; R2 never has any. The controller is also the claimant, at
address 6.

A stolen next key. The holder of the key the tip committed signs a rotation of
their own, below R1's number or at it, and claims it. The confirmed rotation
refutes the claim. Two limits are accepted: a claim on a forged rotation that
nobody answers before it settles suspends for good, as long as that rotation
never gets its joint confirmation and the checkpoint is not convicted, and an
old key with former witnesses can defeat an honest claim. -/
namespace CardanoKeri.Checkpoint.Suspension.Witnesses
open Checkpoint Checkpoint.Suspension Duplicity
open Checkpoint.Suspension.Scenarios (p first second healthy tip moved lastTip booked conviction)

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

def attack : History := booked ++ [(2, .suspend second 6)]

def refutedFlow (payee : Addr) : SFlow :=
  ⟨{ hunter := some { addr := payee, pool := 2 } }, 0, some (payee, 4), 7⟩

def settledFlow : SFlow :=
  { base := { hunter := some { addr := 6, b := 5 } }, stakeOut := some (6, 11) }

/-! ## The attack -/

/-- Given that the log puts R1 before R2, when the controller claims R2 over the
tip, then the claim opens, and R1 is jointly confirmed and available. -/
theorem chain_side_admits_the_reused_claim :
    replay p reuse 0 (.base .keyUnknown) attack = some (.checkpointClaimed tip bet) ∧
      reuse.follows 0 0 second = false ∧ reuse.jointBy 2 tip first = true := by
  decide

/-- Given that claim, when anyone presents any rotation but R1 to `refute`, at
any slot, then it is refused: only R1 has receipts. -/
theorem chain_side_claim_is_refuted_by_nothing_but_r1 (r : Rotation) (other : r ≠ first)
    (payee : Addr) (t : Slot) :
    stepFn p reuse (.refute r payee) t (.checkpointClaimed tip bet) = none := by
  cases ran : stepFn p reuse (.refute r payee) t (.checkpointClaimed tip bet) with
  | none => rfl
  | some pair =>
    have joint := refutation_needs_joint_receipts (f := pair.1) (next := pair.2) ran
    obtain ⟨_, _, row, _⟩ := jointBy_iff.mp joint
    rcases r with ⟨sn, digest⟩
    simp [reuse, tip] at row
    obtain ⟨atTwo, isTwenty, _⟩ := row
    subst atTwo; subst isTwenty
    exact absurd rfl other

/-- Given that claim, when anyone advances to any sequence number but R1's, with
any bond option, at any slot, then it is refused. -/
theorem chain_side_claim_is_advanced_to_nothing_but_r1 (target : Seq) (other : target ≠ 2)
    (op : BondOp) (payee : Addr) (t : Slot) :
    stepFn p reuse (.base (.rotate target op payee)) t
      (.checkpointClaimed tip bet) = none := by
  cases ran : stepFn p reuse (.base (.rotate target op payee)) t
      (.checkpointClaimed tip bet) with
  | none => rfl
  | some pair =>
    obtain ⟨_, read, _⟩ := advance_refutes (f := pair.1) (next := pair.2) ran
    obtain ⟨rotation, rfl, joint⟩ := advance_read_is_joint read
    obtain ⟨_, _, row, _⟩ := jointBy_iff.mp joint
    simp [reuse, tip] at row
    exact absurd row.1 other

/-- The accepted half: the advance to R1's number is taken. The refutation by R1
is accepted too (`reused_claim_refuted_by_r1`). -/
theorem chain_side_claim_is_advanced_to_r1 :
    (stepFn p reuse (.base (.rotate 2 .keep 2)) 3
      (.checkpointClaimed tip bet)).isSome = true := by
  decide

/-- Given that claim, when the window has passed, then settlement pays the
freeze bond and the stake to the controller and suspends the checkpoint. -/
theorem chain_side_reused_claim_settles (t : Slot) (mature : 5 ≤ t) :
    stepFn p reuse .settle t (.checkpointClaimed tip bet) =
      some (settledFlow, .checkpointSuspended tip second) := by
  exact settlement_enabled (show bet.openedAt + p.window ≤ t from mature)

/-! ## R1 and R2 are not duplicity -/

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
presented as its rival, then the conviction is refused from the base state and
from the claimed state. The control shows the same environment, offering a
sibling at R1's own sequence number instead, is accepted. -/
theorem r2_is_no_rival :
    stepFn p r2Rival (.base (.convict 7 (r2Commitment 1 2))) 5
      (.base (.checkpointLive atR1)) = none ∧
    stepFn p r2Rival (.base (.convict 7 (r2Commitment 0 0))) 5
      (.base (.checkpointLive tip)) = none ∧
    stepFn p r2Rival (.base (.convict 7 (r2Commitment 0 0))) 5
      (.checkpointClaimed tip bet) = none ∧
    (stepFn p siblingRival (.base (.convict 7 conviction)) 5
      (.base (.checkpointLive atR1))).isSome = true := by
  decide

/-! ## R1 refutes the reused claim -/

/-- Given the open claim on R2, when anyone presents R1, at any slot from 1 on,
then it advances to R1, pays the refuter the premium and the rest of the stake,
and donates the treasury amount. -/
theorem reused_claim_refuted_by_r1 (payee : Addr) (t : Slot) (confirmed : 1 ≤ t) :
    stepFn p reuse (.refute first payee) t (.checkpointClaimed tip bet) =
      some (refutedFlow payee, .base (.checkpointLive moved)) := by
  have read : reuse.jointBy 1 tip first = true := by decide
  exact Inv.refute_iff.mpr ⟨tip, bet, rfl, by decide, by decide, by decide,
    jointBy_monotone read confirmed, rfl, rfl⟩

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
    replay p reuse 0 (.base .keyUnknown)
        (attack ++ [(3, .refute first 2)]) = some (.base (.checkpointLive moved)) ∧
    stepFn p reuse .settle t (.base (.checkpointLive moved)) = none := by
  exact ⟨by decide, by simp [stepFn]⟩

/-! ## What a refutation leaves open -/

/-- A refuted rotation that was claimed can be claimed again after a refutation
at a lower number: after R1 refutes the claim on R2, R2 does follow R1, opens
the same next keys and has no receipts, so a new claim over it, with a new
stake, opens and settles. The suspension that results is true in effect, since
R2 lacks its quorum. -/
theorem refuted_rotation_can_be_claimed_again :
    replay p reuse 0 (.base .keyUnknown)
        (attack ++ [(3, .refute first 2), (4, .suspend second 6),
          (7, .settle)]) = some (.checkpointSuspended moved second) ∧
    stepFn p reuse (.suspend second 6) 4 (.base (.checkpointLive moved)) =
      some ({ stakeIn := 11 }, .checkpointClaimed moved ⟨6, second, 4, 11⟩) ∧
    reuse.follows 1 2 second = true := by
  exact ⟨by decide, by decide, by decide⟩

/-! ## The single-log premises are satisfiable -/

def reuseLog : EventHistory :=
  .rotation (.rotation (.inception (writerFixture 0 0 .inception) [])
    (writerFixture 0 2 .rotation)) (writerFixture 0 4 .rotation)

/-- Given the log of the story, when the claim is on R1, then the single-log
premise holds, R1 is the first establishment event after the tip, and the claim
is reachable. -/
theorem soundness_premises_are_satisfiable :
    SingleLog reuse tip reuseLog ∧ FirstAfter reuseLog tip.sn first.sn ∧
    replay p reuse 0 (.base .keyUnknown) (booked ++ [(2, .suspend first 4)]) =
      some (.checkpointClaimed tip ⟨4, first, 2, 11⟩) := by
  have positions : establishmentSns reuseLog = [4, 2, 0] := by decide
  refine ⟨fun t r joint => ?_, ?_, by decide⟩
  · obtain ⟨_, _, row, _⟩ := jointBy_iff.mp joint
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

/- One event of a log that uses no key twice: its own key, and the one it
commits as next. The keys are changed and nothing is signed again, so the log
below shows the listed premises only, not a valid log. -/
private def fresh (sn key next : Nat) (kind : EventKind) : SignedEvent :=
  { writerFixture 0 sn kind with
    event := { (writerFixture 0 sn kind).event with keys := [key], nextKeys := [next] } }

def freshLog : EventHistory :=
  .rotation (.rotation (.inception (fresh 0 1 2 .inception) [])
    (fresh 2 2 3 .rotation)) (fresh 4 3 4 .rotation)

/-- The same story over that log: each commitment is opened by the next event of
the log and by nothing else. -/
def keyedOnce : SEnv :=
  { reuse with
    opensNext := fun epoch sn r =>
      (epoch == 0 && sn == 0 && r == first) || (epoch == 1 && sn == 2 && r == second) }

/-- Given a log that uses no key twice and an environment that opens each
commitment as that log committed it, when the claim is on R1, then every premise
of the two refusals of another number holds together, and the claim is
reachable. -/
theorem single_log_without_reuse_premises_are_satisfiable :
    SingleLog keyedOnce tip freshLog ∧ FirstAfter freshLog tip.sn first.sn ∧
    RevealsCommitted freshLog ∧ NoKeyCommittedTwice freshLog ∧
    CommittedAsLogged keyedOnce tip freshLog ∧
    (∀ t r, keyedOnce.jointBy t tip r = true → keyedOnce.opensNext tip.epoch tip.sn r = true) ∧
    replay p keyedOnce 0 (.base .keyUnknown) (booked ++ [(2, .suspend first 4)]) =
      some (.checkpointClaimed tip ⟨4, first, 2, 11⟩) := by
  have positions : establishmentSns freshLog = [4, 2, 0] := by decide
  refine ⟨fun t r joint => ?_, ?_, ?_, ?_, ?_, fun t r joint => ?_, by decide⟩
  · obtain ⟨_, _, row, _⟩ := jointBy_iff.mp joint
    have target : r.sn = 2 := by
      simp [keyedOnce, reuse, tip] at row
      exact row.1
    simp [positions, target]
  · refine ⟨by simp [positions, first], by decide, fun s member above => ?_⟩
    rw [positions] at member
    simp [tip, first] at member above ⊢
    rcases member with rfl | rfl | rfl
    · exact Nat.le_of_lt (by decide)
    · exact Nat.le_refl _
    · exact absurd above (by decide)
  · simp only [freshLog, RevealsCommitted]
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, trivial⟩ <;> decide
  · unfold NoKeyCommittedTwice
    decide
  · refine ⟨(fresh 0 1 2 .inception).event, by simp [freshLog, establishmentEvents], by decide,
      fun ev member r same opens k key => ?_⟩
    have isFirst : r = first := by simpa [keyedOnce, reuse, tip] using opens
    subst isFirst
    simp only [freshLog, establishmentEvents, List.mem_cons, List.not_mem_nil, or_false] at member
    rcases member with rfl | rfl | rfl
    · exact absurd same (by decide)
    · exact key
    · exact absurd same (by decide)
  · obtain ⟨_, _, row, _⟩ := jointBy_iff.mp joint
    rcases r with ⟨sn, digest⟩
    simp [keyedOnce, reuse, tip] at row
    obtain ⟨atTwo, isTwenty, _⟩ := row
    subst atTwo; subst isTwenty
    decide

/-! ## What a colluding quorum can still do -/

/-- A rotation at sequence number 1, forked from the tip: it conflicts with the
log's interaction event there. It opens the committed next keys, is signed and
has receipts from a colluding quorum. -/
def forked : Rotation := ⟨1, 10⟩

/-- A sibling of R1: its sequence number, another digest. -/
def sibling : Rotation := ⟨2, 21⟩

def fork : SEnv :=
  { env := rotationEnv [(0, 0, 1)]
    follows := fun epoch sn r => epoch == 0 && sn == 0 && r == first
    opensNext := fun epoch sn r => epoch == 0 && sn == 0 && (r == first || r == forked)
    signed := fun r => r == first || r == forked
    confirmation := fun epoch sn target =>
      if epoch == 0 && sn == 0 && target == 1 then some (10, 1) else none }

def honestClaim : Claim := ⟨4, first, 2, 11⟩

/-- The same confirmation from former witnesses that never saw R1, this time at
R1's own number. -/
def staleWitnesses : SEnv :=
  { env := rotationEnv [(0, 0, 2)]
    follows := fun epoch sn r => epoch == 0 && sn == 0 && r == first
    opensNext := fun epoch sn r => epoch == 0 && sn == 0 && (r == first || r == sibling)
    signed := fun r => r == first || r == sibling
    confirmation := fun epoch sn target =>
      if epoch == 0 && sn == 0 && target == 2 then some (21, 3) else none }

/-- Given an honest claim on the first following rotation, when a colluding or
former quorum receipts another rotation signed with the old key, at a lower
sequence number or at the claimed one, then it refutes the claim, by a
refutation or by an advance. The same rotation advances the unclaimed
checkpoint. Each is shown to be accepted here; what a refutation pays is shown
in `forged_claim_costs_the_thief_the_stake`. -/
theorem old_key_defeats_an_honest_claim :
    (replay p fork 0 (.base .keyUnknown) (booked ++ [(2, .suspend first 4)]) =
        some (.checkpointClaimed tip honestClaim) ∧
      (stepFn p fork (.refute forked 2) 3 (.checkpointClaimed tip honestClaim)).isSome = true ∧
      (stepFn p fork (.base (.rotate 1 .keep 2)) 3
        (.checkpointClaimed tip honestClaim)).isSome = true ∧
      (stepFn p fork (.base (.rotate 1 .keep 2)) 3
        (.base (.checkpointLive tip))).isSome = true) ∧
    (replay p staleWitnesses 0 (.base .keyUnknown) (booked ++ [(2, .suspend first 4)]) =
        some (.checkpointClaimed tip honestClaim) ∧
      (stepFn p staleWitnesses (.refute sibling 2) 3
        (.checkpointClaimed tip honestClaim)).isSome = true ∧
      (stepFn p staleWitnesses (.base (.rotate 2 .keep 2)) 3
        (.checkpointClaimed tip honestClaim)).isSome = true ∧
      (stepFn p staleWitnesses (.base (.rotate 2 .keep 2)) 3
        (.base (.checkpointLive tip))).isSome = true) := by
  exact ⟨⟨by decide, by decide, by decide, by decide⟩,
    ⟨by decide, by decide, by decide, by decide⟩⟩

/-- R2 with its receipts, in a log that committed the same next keys twice. -/
def reusedLater : SEnv :=
  { env := rotationEnv [(0, 0, 4)]
    follows := reuse.follows
    opensNext := fun epoch sn r => epoch == 0 && sn == 0 && (r == first || r == second)
    signed := fun r => r == first || r == second
    confirmation := fun epoch sn target =>
      if epoch == 0 && sn == 0 && target == 4 then some (40, 1) else none }

/-- Given a claim on R1 in a log that used keys again, when R2, a later rotation
with its receipts, is presented, then it refutes: there is no upper bound, and
the refusal of another number needs that no key is committed twice. -/
theorem later_rotation_with_reused_keys_refutes :
    replay p reusedLater 0 (.base .keyUnknown) (booked ++ [(2, .suspend first 4)]) =
      some (.checkpointClaimed tip honestClaim) ∧
    (stepFn p reusedLater (.refute second 2) 3
      (.checkpointClaimed tip honestClaim)).isSome = true := by
  exact ⟨by decide, by decide⟩

/-! ## A claim nobody answers -/

/-- Given R1 without its quorum, when the controller claims R2, then R1 refutes
nothing at any slot and the claim settles. The suspension is true in effect:
the authentic next rotation, R1, lacks its quorum. -/
theorem unconfirmed_r1_lets_the_reused_claim_settle (t : Slot) (payee : Addr) :
    replay p unconfirmed 0 (.base .keyUnknown) attack =
      some (.checkpointClaimed tip bet) ∧
    stepFn p unconfirmed (.refute first payee) t (.checkpointClaimed tip bet) = none ∧
    stepFn p unconfirmed .settle 5 (.checkpointClaimed tip bet) =
      some (settledFlow, .checkpointSuspended tip second) := by
  have no : unconfirmed.names tip first = false := by decide
  exact ⟨by decide, by simp [stepFn, bet, Checkpoint.Suspension.refute, no, guard], by decide⟩

/-- Given the claim on R2 settled before anyone used R1, when anyone brings R1,
as a refutation, by lifting or by advancing, or tries to lift with R2, then each
is refused at every slot: only the claimed rotation lifts, and R2 never gets the
receipts its lift needs. -/
theorem settled_reused_claim_is_not_lifted_by_r1 (t : Slot) (payee : Addr) (op : BondOp) :
    stepFn p reuse (.refute first payee) t (.checkpointSuspended tip second) = none ∧
    stepFn p reuse (.lift first payee) t (.checkpointSuspended tip second) = none ∧
    stepFn p reuse (.base (.rotate 2 op payee)) t
      (.checkpointSuspended tip second) = none ∧
    stepFn p reuse (.lift second payee) t (.checkpointSuspended tip second) =
      none := by
  have no : reuse.names tip second = false := by decide
  have other : (first == second) = false := by decide
  exact ⟨by simp [stepFn], by simp [stepFn, stepFn, other, guard],
    by simp [stepFn, stepFn],
    by simp [stepFn, stepFn, no, guard]⟩

/-! ## A stolen next key -/

/-- Signed with the stolen key, above the checkpoint Alice reaches with R1. -/
def ahead : Rotation := ⟨3, 22⟩

/-- Alice's log: R1, then R2, both confirmed. The holder of the key the tip
committed also signed `forked`, at the number of the interaction event before
R1, `sibling`, at R1's number, and `ahead`, above the checkpoint Alice reaches
with R1. No former witness confirmed any of them. -/
def stolen : SEnv :=
  { env := rotationEnv [(0, 0, 2), (1, 2, 4)]
    follows := fun epoch sn r =>
      (epoch == 0 && sn == 0 && r == first) || (epoch == 1 && sn == 2 && r == second)
    opensNext := fun epoch sn r =>
      (epoch == 0 && sn == 0 && (r == first || r == sibling || r == forked || r == ahead)) ||
        (epoch == 1 && sn == 2 && r == second)
    signed := fun r => r == first || r == second || r == sibling || r == forked || r == ahead
    confirmation := fun epoch sn target =>
      if epoch == 0 && sn == 0 && target == 2 then some (20, 1)
      else if epoch == 1 && sn == 2 && target == 4 then some (40, 1) else none }

/-- Given the stolen key, when the thief claims after Alice's rotation was
confirmed, then the claim opens at Alice's number or at a lower one, and no
confirmation matches either forged rotation. -/
theorem thief_can_claim_at_either_number :
    stolen.jointBy 1 tip first = true ∧
    replay p stolen 0 (.base .keyUnknown) (booked ++ [(2, .suspend sibling 4)]) =
      some (.checkpointClaimed tip ⟨4, sibling, 2, 11⟩) ∧
    replay p stolen 0 (.base .keyUnknown) (booked ++ [(2, .suspend forked 4)]) =
      some (.checkpointClaimed tip ⟨4, forked, 2, 11⟩) ∧
    stolen.names tip sibling = false ∧ stolen.names tip forked = false := by
  exact ⟨by decide, by decide, by decide, by decide, by decide⟩

/-- Given a thief's claim on a forged rotation, at Alice's number or at a lower
one, when anyone submits Alice's confirmed rotation before the settlement, by a
refutation or by an advance, then the checkpoint follows it, and the next
rotation moves it to Alice's last one. -/
theorem forged_claim_ends_live :
    replay p stolen 0 (.base .keyUnknown)
        (booked ++ [(2, .suspend sibling 4), (3, .refute first 2),
          (3, .base (.rotate 4 .keep 2))]) = some (.base (.checkpointLive lastTip)) ∧
    replay p stolen 0 (.base .keyUnknown)
        (booked ++ [(2, .suspend forked 4), (3, .refute first 2),
          (3, .base (.rotate 4 .keep 2))]) = some (.base (.checkpointLive lastTip)) ∧
    replay p stolen 0 (.base .keyUnknown)
        (booked ++ [(2, .suspend sibling 4), (3, .base (.rotate 2 .keep 2))]) =
      some (.base (.checkpointLive moved)) ∧
    replay p stolen 0 (.base .keyUnknown)
        (booked ++ [(2, .suspend forked 4), (3, .base (.rotate 2 .keep 2))]) =
      some (.base (.checkpointLive moved)) := by
  exact ⟨by decide, by decide, by decide, by decide⟩

/-- Given the thief's claim at Alice's number or at the lower one, when a stranger refutes it with
Alice's rotation, then the thief loses the stake: the stranger takes 4 of 11
with the premium and the treasury takes 7. -/
theorem forged_claim_costs_the_thief_the_stake :
    stepFn p stolen (.refute first 2) 3 (.checkpointClaimed tip ⟨4, sibling, 2, 11⟩) =
      some (refutedFlow 2, .base (.checkpointLive moved)) ∧
    stepFn p stolen (.refute first 2) 3 (.checkpointClaimed tip ⟨4, forked, 2, 11⟩) =
      some (refutedFlow 2, .base (.checkpointLive moved)) := by
  exact ⟨by decide, by decide⟩

/-- Given the refuted claim, when the thief claims again with the stolen key, at
a number the checkpoint has reached or passed, or at a higher one, then it is
refused: at a higher number because the checkpoint now commits to other keys.
Where the commitment still is the old one, the rotation at the higher number is
claimed. -/
theorem stolen_key_opens_no_second_claim (t : Slot) (payee : Addr) :
    stepFn p stolen (.suspend sibling payee) t (.base (.checkpointLive moved)) = none ∧
    stepFn p stolen (.suspend forked payee) t (.base (.checkpointLive moved)) = none ∧
    stepFn p stolen (.suspend ahead payee) t (.base (.checkpointLive moved)) = none ∧
    (stepFn p stolen (.suspend ahead 6) 2 (.base (.checkpointLive tip))).isSome = true := by
  have same : stolen.committedRotation moved sibling = false := by decide
  have lower : stolen.committedRotation moved forked = false := by decide
  have higher : stolen.committedRotation moved ahead = false := by decide
  exact ⟨by simp [stepFn, same], by simp [stepFn, lower], by simp [stepFn, higher], by decide⟩

/-- Given a claim on either forged rotation that nobody answers before it
settles, then every later history without a conviction leaves the checkpoint
suspended on the forged rotation at the same position, although Alice's rotation
is confirmed. -/
theorem unanswered_forged_claim_is_permanent {forged : Rotation}
    (which : forged = sibling ∨ forged = forked) :
    replay p stolen 0 (.base .keyUnknown)
        (booked ++ [(2, .suspend forged 4), (5, .settle)]) =
      some (.checkpointSuspended tip forged) ∧
    ∀ (t : Slot) (h : History) (out : SState),
      (∀ u payee commitment, (u, SAction.base (.convict payee commitment)) ∉ h) →
      replay p stolen t (.checkpointSuspended tip forged) h = some out →
      ∃ live, out = .checkpointSuspended live forged ∧ live.sn = tip.sn := by
  have no : stolen.names tip forged = false := by rcases which with rfl | rfl <;> decide
  refine ⟨by rcases which with rfl | rfl <;> decide, fun t h out unconvicted done => ?_⟩
  obtain ⟨live, eq, _, sn⟩ := unconfirmed_suspension_is_permanent
    (fun u => by simp [SEnv.jointBy, no]) unconvicted done
  exact ⟨live, eq, sn⟩

/-- Alice's rotation R1 gets its outgoing quorum only at slot 9. -/
def lateQuorum : SEnv :=
  { stolen with
    confirmation := fun epoch sn target =>
      if epoch == 0 && sn == 0 && target == 2 then some (20, 9) else none }

/-- Given Alice's own rotation still without its outgoing quorum, when a thief
claims a forged one at Alice's number or at a lower one, then nobody can answer:
before slot 9 Alice's rotation is accepted neither as a refutation nor as an
advance that keeps the bond. The claim settles, and Alice's rotation, confirmed at slot 9, does not
lift it. -/
theorem late_confirmation_answers_nothing {forged : Rotation}
    (which : forged = sibling ∨ forged = forked) (t : Slot) (early : t < 9) (payee : Addr)
    (u : Slot) :
    replay p lateQuorum 0 (.base .keyUnknown) (booked ++ [(2, .suspend forged 4)]) =
      some (.checkpointClaimed tip ⟨4, forged, 2, 11⟩) ∧
    stepFn p lateQuorum (.refute first payee) t
      (.checkpointClaimed tip ⟨4, forged, 2, 11⟩) = none ∧
    stepFn p lateQuorum (.base (.rotate 2 .keep payee)) t
      (.checkpointClaimed tip ⟨4, forged, 2, 11⟩) = none ∧
    replay p lateQuorum 0 (.base .keyUnknown)
        (booked ++ [(2, .suspend forged 4), (5, .settle)]) =
      some (.checkpointSuspended tip forged) ∧
    lateQuorum.jointBy 9 tip first = true ∧
    stepFn p lateQuorum (.lift first payee) u (.checkpointSuspended tip forged) = none := by
  have shut : ∀ r : Rotation, r.sn = 2 → lateQuorum.jointBy t tip r ≠ true := by
    intro r two joint
    obtain ⟨_, _, row, byNow⟩ := jointBy_iff.mp joint
    rw [two] at row
    simp [lateQuorum, tip] at row
    obtain ⟨_, nine⟩ := row
    subst nine
    exact absurd (Nat.lt_of_le_of_lt byNow early) (Nat.lt_irrefl 9)
  have other : (first == forged) = false := by rcases which with rfl | rfl <;> decide
  refine ⟨by rcases which with rfl | rfl <;> decide, ?_, ?_,
    by rcases which with rfl | rfl <;> decide, by decide, by simp [stepFn, other, guard]⟩
  · cases ran : stepFn p lateQuorum (.refute first payee) t
        (.checkpointClaimed tip ⟨4, forged, 2, 11⟩) with
    | none => rfl
    | some pair =>
      exact absurd (refutation_needs_joint_receipts (f := pair.1) (next := pair.2) ran)
        (shut first rfl)
  · cases ran : stepFn p lateQuorum (.base (.rotate 2 .keep payee)) t
        (.checkpointClaimed tip ⟨4, forged, 2, 11⟩) with
    | none => rfl
    | some pair =>
      obtain ⟨_, read, _⟩ := advance_refutes (f := pair.1) (next := pair.2) ran
      obtain ⟨rotation, two, joint⟩ := advance_read_is_joint read
      exact absurd joint (shut rotation two)

/-- Alice's rotation R1 was never confirmed: Alice replaced those witnesses. The
thief's `forked` is confirmed at slot 9 by the former witnesses, who never saw
R1. -/
def abandoned : SEnv :=
  { env := rotationEnv [(0, 0, 1)]
    follows := fun epoch sn r => epoch == 0 && sn == 0 && r == first
    opensNext := fun epoch sn r => epoch == 0 && sn == 0 && (r == first || r == forked)
    signed := fun r => r == first || r == forked
    confirmation := fun epoch sn target =>
      if epoch == 0 && sn == 0 && target == 1 then some (10, 9) else none }

/-- Given a checkpoint suspended on Alice's unconfirmed rotation, when former
witnesses later confirm another rotation signed with the old key, then it does
not lift the suspension and no advance is accepted, at any slot, though a
checkpoint that is not suspended follows it. This is why the lift takes only the
rotation the claim was settled on. -/
theorem old_key_cannot_revive_a_suspended_checkpoint (t : Slot) (payee : Addr)
    (target : Seq) (op : BondOp) :
    replay p abandoned 0 (.base .keyUnknown)
        (booked ++ [(2, .suspend first 4), (5, .settle)]) =
      some (.checkpointSuspended tip first) ∧
    stepFn p abandoned (.lift forked payee) t (.checkpointSuspended tip first) = none ∧
    stepFn p abandoned (.base (.rotate target op payee)) t
      (.checkpointSuspended tip first) = none ∧
    abandoned.jointBy 9 tip forked = true ∧
    (stepFn p abandoned (.base (.rotate 1 .keep 2)) 9
      (.base (.checkpointLive tip))).isSome = true := by
  have other : (forked == first) = false := by decide
  exact ⟨by decide, by simp [stepFn, other, guard], by simp [stepFn], by decide, by decide⟩

/-! ## One witness per guard of the refutation -/

def evidence (confirmedDigest target : Nat) (firstSlot : Slot) (opens signs : Bool) : SEnv :=
  { env := rotationEnv [(0, 0, 1), (0, 0, 2), (0, 0, 4)]
    follows := fun _ _ _ => true
    opensNext := fun _ _ r => r == second || opens
    signed := fun r => r == second || signs
    confirmation := fun epoch sn t =>
      if epoch == 0 && sn == 0 && t == target then some (confirmedDigest, firstSlot) else none }

/-- The claim on R2 of the guard witnesses, and the refutation over it. -/
def present (e : SEnv) (r : Rotation) (t : Slot) : Option (SFlow × SState) :=
  stepFn p e (.refute r 2) t (.checkpointClaimed tip bet)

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

/-- Given one claim on R1, at number 2, when a confirmed, committed, signed
rotation is presented, then it refutes at a lower number, at the same number and
at a higher one: the claimed number is no bound. -/
theorem no_bound_from_the_claimed_number :
    (stepFn p (evidence 10 1 1 true true) (.refute forked 2) 3
      (.checkpointClaimed tip honestClaim)).isSome = true ∧
    (stepFn p (evidence 21 2 1 true true) (.refute sibling 2) 3
      (.checkpointClaimed tip honestClaim)).isSome = true ∧
    (stepFn p (evidence 40 4 1 true true) (.refute second 2) 3
      (.checkpointClaimed tip honestClaim)).isSome = true := by
  exact ⟨by decide, by decide, by decide⟩

/-- Given the refutation that succeeds, then the flow pays exactly the
presenter the premium and the rest of the stake, donates the treasury amount
and leaves a base checkpoint state at the refuting rotation. -/
theorem guard_payment :
    present (evidence 10 1 1 true true) forked 3 =
      some (refutedFlow 2, .base (.checkpointLive { moved with sn := 1 })) := by
  decide

#print axioms chain_side_admits_the_reused_claim
#print axioms chain_side_claim_is_refuted_by_nothing_but_r1
#print axioms chain_side_claim_is_advanced_to_nothing_but_r1
#print axioms chain_side_claim_is_advanced_to_r1
#print axioms chain_side_reused_claim_settles
#print axioms r2_is_no_rival
#print axioms reused_claim_refuted_by_r1
#print axioms refuted_claimant_loses_the_stake
#print axioms refuted_reused_claim_cannot_settle
#print axioms refuted_rotation_can_be_claimed_again
#print axioms soundness_premises_are_satisfiable
#print axioms single_log_without_reuse_premises_are_satisfiable
#print axioms old_key_defeats_an_honest_claim
#print axioms later_rotation_with_reused_keys_refutes
#print axioms unconfirmed_r1_lets_the_reused_claim_settle
#print axioms settled_reused_claim_is_not_lifted_by_r1
#print axioms thief_can_claim_at_either_number
#print axioms forged_claim_ends_live
#print axioms forged_claim_costs_the_thief_the_stake
#print axioms stolen_key_opens_no_second_claim
#print axioms unanswered_forged_claim_is_permanent
#print axioms late_confirmation_answers_nothing
#print axioms old_key_cannot_revive_a_suspended_checkpoint
#print axioms no_bound_from_the_claimed_number
#print axioms guard_control
#print axioms guard_commitment
#print axioms guard_signature
#print axioms guard_digest
#print axioms guard_receipt_time
#print axioms guard_payment

end CardanoKeri.Checkpoint.Suspension.Witnesses
