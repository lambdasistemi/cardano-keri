import CardanoKeri.Necessity.Steps

/-! Controls on the two statements themselves: ordinary transactions that they must not
refuse. -/

namespace CardanoKeri.Necessity

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Checkpoint CardanoKeri.Checkpoint
open CardanoKeri.Necessity.History

set_option maxRecDepth 20000
set_option maxHeartbeats 4000000

/-- A second input of the payer's side, held by another key: no script runs for it. -/
def otherKeyInput : Edit where
  inputs := (· ++ [cash 95 0 6 10])
  outputs := changeLast fun change => { change with lovelace := change.lovelace + 10 }

/-- A further key input leaves the script statement true and the model's acceptance unchanged. -/
theorem second_key_input_runs_no_script :
    Accepted (otherKeyInput.apply regObs) ∧
      OnlyDeploymentScripts runScripts runScript (otherKeyInput.apply regObs) := by decide

/-- A release whose ledger form of an address differs from the form outputs are read in. -/
def converting : Interpretation := { i with refundTo := fun address => some (address + 1000) }

/-- A refund paid to the address whose converted form the checkpoint records is accounted. -/
theorem converted_refund_is_accounted :
    CheckpointNothingButPayments converting active 11 ⟨7, none⟩ advanced
      { refund := some { addr := 1042, pool := 4 } } .absent
      (observation [advanced] [cash 1 0 42 4] []) := by decide

/-- The same refund paid to the unconverted number is not. -/
theorem unconverted_refund_is_unaccounted :
    ¬ CheckpointNothingButPayments converting active 11 ⟨7, none⟩ advanced
      { refund := some { addr := 1042, pool := 4 } } .absent
      (observation [advanced] [cash 1 0 1042 4] []) := by decide

/-- At the run's premium of one, the run's rotation leaves a pool of four and freeze is refused:
the freeze rows cannot run there. -/
theorem freeze_refused_at_premium_one (now : Slot) (flow : Flow) (state : Checkpoint.State) :
    ¬ Step Examples.p (Examples.env 11) (.freeze 2 6) now (.present Examples.rotatedLive)
      flow state := by
  intro step
  cases step with
  | freeze _ _ _ _ _ drained => exact absurd drained (by decide)

/-- The terms of premium five are not the run's: the run's release does not accept a booking
under them, and the release that carries them does. -/
theorem premium_five_needs_its_own_release :
    ¬ accepted i aenv rp p5 release regObs = true ∧
      accepted (releaseTerms p5) aenv rp p5 release regObs = true := by decide

end CardanoKeri.Necessity
