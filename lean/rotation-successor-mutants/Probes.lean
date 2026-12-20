import CardanoKeri.ApplicationRotationRefusals

/-! The named observations of the rotation-successor mutants. Each is the executable instance of
the guard its ledger row names, held against the faulty successors of
`CardanoKeri.Application.Custody.RotationRefusals` and the honest one. -/
namespace CardanoKeri.Application.Custody.RotationRefusals
open SingularApplicationHeld
open Singular (TokenId)
open Checkpoint Checkpoint.Examples

def probeToken : TokenId := ⟨7, 1⟩
def otherToken : TokenId := ⟨7, 2⟩
def registryTerms : CardanoKeri.Registry.Params := origin.parameters

def checks : List (String × Bool) := [
  ("offScript", decide (¬ SuccessorAtScript (spent probeToken) (offScript probeToken))),
  ("staked", decide (¬ SuccessorAtScript (spent probeToken) (staked probeToken))),
  ("hollow", decide (¬ SuccessorHoldsItsState Checkpoint.Examples.p registryTerms probeToken
    (.present rotatedLive) (hollow probeToken))),
  ("padded", decide (¬ SuccessorHoldsItsState Checkpoint.Examples.p registryTerms probeToken
    (.present rotatedLive) (padded probeToken otherToken))),
  ("honest", decide (SuccessorAtScript (spent probeToken) (honest probeToken) ∧
    SuccessorHoldsItsState Checkpoint.Examples.p registryTerms probeToken (.present rotatedLive)
      (honest probeToken)))]

#eval checks.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Application.Custody.RotationRefusals
