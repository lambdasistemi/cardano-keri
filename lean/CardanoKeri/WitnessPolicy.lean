import CardanoKeri.CheckpointEventHistory
import CardanoKeri.WitnessQuorum

/-! Eligibility of a checkpoint history in a newly created registry.
The creation transaction fixes the fault bound. The booking transaction
authenticates inception, and each advance authenticates the spent checkpoint.
Receipt verification over signed bytes uses Duplicity's primitive interpretation. -/
namespace CardanoKeri.JointWitnessRotation
open Duplicity Checkpoint

def witnessedInception (aid : Nat) (event : SignedEvent) (roster : List Nat) : Bool :=
  !roster.isEmpty && 0 < event.event.witnessThreshold &&
    event.event.witnessThreshold ≤ roster.length && inceptionWrites aid event roster

end CardanoKeri.JointWitnessRotation

namespace CardanoKeri.Checkpoint
open Duplicity JointWitnessRotation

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
