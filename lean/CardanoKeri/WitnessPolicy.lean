import CardanoKeri.CheckpointEventHistory

/-! Eligibility of a checkpoint history in a newly created registry.
The creation transaction fixes the fault bound. The booking transaction
authenticates inception, and each advance authenticates the spent checkpoint.
Receipt verification over signed bytes uses Duplicity's primitive interpretation. -/
namespace CardanoKeri.JointWitnessRotation
open Duplicity Checkpoint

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

def witnessedInception (aid : Nat) (event : SignedEvent) (roster : List Nat) : Bool :=
  !roster.isEmpty && 0 < event.event.witnessThreshold &&
    event.event.witnessThreshold ≤ roster.length && inceptionWrites aid event roster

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

def WitnessProfile.inception (profile : WitnessProfile) (aid : Nat) : EventHistory → Bool
  | .inception e ws => match profile with
    | .abandoned => inceptionWrites aid e ws
    | .joint _ => witnessedInception aid e ws
  | .rotation .. => false

def WitnessProfile.qualified (profile : WitnessProfile) (aid : Nat) : EventHistory → Bool
  | .inception e ws => profile.inception aid (.inception e ws)
  | .rotation prev e => profile.qualified aid prev && profile.rotation prev.predecessor e

/-- Given a qualified history, every event also satisfies ordinary authentication. -/
theorem WitnessProfile.authenticated {profile : WitnessProfile} {aid h}
    (ok : profile.qualified aid h = true) : h.authenticated aid = true := by
  induction h with
  | inception e ws =>
    cases profile with
    | abandoned => exact ok
    | joint p => exact (Bool.and_eq_true_iff.mp ok).2
  | rotation prev e ih =>
    exact Bool.and_eq_true_iff.mpr ⟨ih (Bool.and_eq_true_iff.mp ok).1,
      WitnessProfile.rotation_valid (Bool.and_eq_true_iff.mp ok).2⟩

end CardanoKeri.Checkpoint
