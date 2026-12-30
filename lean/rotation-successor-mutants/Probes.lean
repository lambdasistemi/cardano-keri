import CardanoKeri.ApplicationRotationRefusals
import CardanoKeri.CheckpointSuspensionScenarios

/-! The named observations of the rotation-successor mutants. Each is the executable instance of
the guard its ledger row names, held against the faulty successors of
`CardanoKeri.Application.Custody.RotationRefusals`, the honest one and a spent output holding too much. -/
namespace CardanoKeri.Application.Custody.RotationRefusals
open SingularApplicationHeld
open Singular (TokenId)
open Checkpoint Checkpoint.Examples

def probeToken : TokenId := ⟨7, 1⟩
def otherToken : TokenId := ⟨7, 2⟩
def registryTerms : CardanoKeri.Registry.Params := origin.parameters

/-- A spent output holding `n` lovelace. -/
def spentHolding (n : Nat) : ObservedOutput := ⟨⟨102, 1⟩, 111, n, .application 777, [(probeToken, 1)], none⟩

def checks : List (String × Bool) := [
  ("offScript", decide (¬ SuccessorAtScript (spent probeToken) (offScript probeToken))),
  ("staked", decide (¬ SuccessorAtScript (spent probeToken) (staked probeToken))),
  ("hollow", decide (¬ SuccessorHoldsItsState Checkpoint.Examples.p registryTerms probeToken
    (.checkpointLive rotatedLive) (hollow probeToken))),
  ("padded", decide (¬ SuccessorHoldsItsState Checkpoint.Examples.p registryTerms probeToken
    (.checkpointLive rotatedLive) (padded probeToken otherToken))),
  ("honest", decide (SuccessorAtScript (spent probeToken) (honest probeToken) ∧
    SuccessorHoldsItsState Checkpoint.Examples.p registryTerms probeToken (.checkpointLive rotatedLive)
      (honest probeToken))),
  ("spentOverfunded", decide (¬ SpentHoldsItsState Suspension.Scenarios.p registryTerms
    (.base (.checkpointLive live))
    (spentHolding (registryTerms.Mc + (Suspension.SState.base (.checkpointLive live)).held
      Suspension.Scenarios.p + 1)))),
  ("spentHolds", decide (SpentHoldsItsState Suspension.Scenarios.p registryTerms
    (.base (.checkpointLive live))
    (spentHolding (registryTerms.Mc + (Suspension.SState.base (.checkpointLive live)).held
      Suspension.Scenarios.p))))]

#eval checks.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Application.Custody.RotationRefusals
