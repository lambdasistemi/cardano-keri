import CardanoKeri.Necessity.Steps

/-! Controls on the two statements themselves: ordinary transactions that they must not
refuse. -/

namespace CardanoKeri.Necessity

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Checkpoint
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

end CardanoKeri.Necessity
