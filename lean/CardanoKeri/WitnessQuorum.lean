import CardanoKeri.Duplicity

/-! The outgoing witness quorum and the rule a registry fixes at its creation.
An advance and a conviction judge a rotation by the same definition, so both sit
below the conviction's decoded input. -/
namespace CardanoKeri.JointWitnessRotation
open Duplicity

structure Policy where
  maxEquivocators : Nat
  deriving Repr, DecidableEq, Lean.ToJson, Lean.FromJson

def Policy.required (policy : Policy) (poolSize : Nat) : Nat :=
  (poolSize + policy.maxEquivocators) / 2 + 1

/-- Given the creator's fault bound, when the roster has N members, then this
is the least count whose doubled value exceeds N plus the fault bound. -/
theorem required_minimum (policy : Policy) (n m : Nat) :
    policy.required n ≤ m ↔ n + policy.maxEquivocators < 2 * m := by
  unfold Policy.required
  omega

def outgoing (prior : Predecessor) (candidate : SignedEvent) : List Nat :=
  prior.witnesses.filter (verifiedSigners candidate.event candidate.receipts).contains

/-- The members of one roster whose receipts stand on both events. -/
def commonWitnesses (prior : Predecessor) (a b : SignedEvent) : List Nat :=
  prior.witnesses.filter fun w =>
    (verifiedSigners a.event a.receipts).contains w && (verifiedSigners b.event b.receipts).contains w

def accepts (policy : Policy) (prior : Predecessor) (candidate : SignedEvent) : Bool :=
  rotationValid prior candidate &&
    policy.required prior.witnesses.length ≤ (outgoing prior candidate).length

/-- Given a roster and two signer sets, counting both sides counts at most
one per member plus a second count for each member in their intersection. -/
private theorem count_overlap (roster : List Nat) (a b : Nat → Bool) :
    (roster.filter a).length + (roster.filter b).length ≤
      roster.length + (roster.filter (fun w => a w && b w)).length := by
  induction roster with
  | nil => simp
  | cons w ws ih =>
    cases ha : a w <;> cases hb : b w <;> simp [ha, hb, List.filter] at * <;> omega

/-- Given two events that both meet the minimum over one roster, then more members than the fault
bound have receipts on both. -/
theorem quorums_share_more_than_F (policy : Policy) (prior : Predecessor) (a b : SignedEvent)
    (first : accepts policy prior a = true) (second : accepts policy prior b = true) :
    policy.maxEquivocators < (commonWitnesses prior a b).length := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at first second
  have overlap := count_overlap prior.witnesses
    (verifiedSigners a.event a.receipts).contains (verifiedSigners b.event b.receipts).contains
  have lower := (required_minimum policy prior.witnesses.length
    (policy.required prior.witnesses.length)).mp (Nat.le_refl _)
  unfold outgoing at first second
  unfold commonWitnesses
  omega

end CardanoKeri.JointWitnessRotation

namespace CardanoKeri.Checkpoint
open Duplicity JointWitnessRotation

inductive WitnessProfile where
  | abandoned
  | joint (policy : Policy)
  deriving Repr, DecidableEq, Lean.ToJson, Lean.FromJson

def WitnessProfile.rotation : WitnessProfile → Predecessor → SignedEvent → Bool
  | .abandoned => rotationValid
  | .joint policy => accepts policy

/-- Given a rotation accepted under either profile, its ordinary KERI checks pass. -/
theorem WitnessProfile.rotation_valid {profile : WitnessProfile} {prior event}
    (pass : profile.rotation prior event = true) : rotationValid prior event = true := by
  cases profile with
  | abandoned => exact pass
  | joint policy => exact (Bool.and_eq_true_iff.mp pass).1

end CardanoKeri.Checkpoint
