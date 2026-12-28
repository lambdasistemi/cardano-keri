import CardanoKeri.Duplicity

/-! The outgoing witness quorum and the rule a registry fixes at its creation.
An advance and a conviction judge a rotation by the same definition, so both sit
below the conviction's decoded input. -/
namespace CardanoKeri.JointWitnessRotation
open Duplicity

structure Policy where
  maxEquivocators : Nat
  deriving Repr, DecidableEq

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

def accepts (policy : Policy) (prior : Predecessor) (candidate : SignedEvent) : Bool :=
  rotationValid prior candidate &&
    policy.required prior.witnesses.length ≤ (outgoing prior candidate).length

end CardanoKeri.JointWitnessRotation

namespace CardanoKeri.Checkpoint
open Duplicity JointWitnessRotation

inductive WitnessProfile where
  | abandoned
  | joint (policy : Policy)
  deriving Repr, DecidableEq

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
