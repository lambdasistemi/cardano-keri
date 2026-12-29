import CardanoKeri.CheckpointSuspensionScenarios

/-! JSON trace probe for the suspension examples. Run with --examples to emit
inputs, or supply one JSON input on stdin. All traces begin absent. -/
open Lean (Json toJson fromJson?)
open CardanoKeri.Checkpoint.Suspension
open CardanoKeri.Checkpoint.Suspension.Scenarios

deriving instance Lean.ToJson, Lean.FromJson for Rotation
deriving instance Lean.ToJson, Lean.FromJson for Claim
deriving instance Lean.ToJson, Lean.FromJson for SAction
deriving instance Lean.ToJson for SState
deriving instance Lean.ToJson for SFlow

structure Input where
  evidence : EvidenceTable
  steps : History
  deriving Lean.ToJson, Lean.FromJson

def examples : List Input := [
  ⟨healthy, claimed ++ [(3, .refute first 2), (5, .settle)]⟩,
  ⟨reusedKeys, reusedClaim ++ [(3, .refuteEarlier first 2), (5, .settle)]⟩,
  ⟨healthy, claimed ++ [(8, .base (.rotate 2 .keep 2))]⟩,
  ⟨missing, settled⟩,
  ⟨late, settled ++ [(9, .lift first 3)]⟩,
  ⟨{ signature := false }, claimed⟩,
  ⟨healthy, emptySettled ++ [(6, .base (.convict 7 conviction))]⟩,
  ⟨healthy, emptyClaim ++ [(5, .base (.convict 7 conviction))]⟩]

def observe (t : Nat) (s : SState) : Json := Json.mkObj [
  ("state", toJson s), ("held", toJson (s.held p)), ("stake", toJson s.stakeHeld),
  ("bond", toJson (s.bHeld p)), ("keys", toJson (consumableKeys p t s)),
  ("anchors", toJson (consumableAnchors p t s))]

def execute (input : Input) : Except String Json := do
  if input.steps.isEmpty then throw "empty history"
  let mut previous := 0
  let mut state := SState.ordinary .keyUnknown
  let mut rows := #[]
  for (t, a) in input.steps do
    if t < previous then throw "decreasing slot"
    let before := observe t state
    let mut result := Json.null
    if let some (f, next) := stepFn p input.evidence.read a t state then
      state := next
      result := Json.mkObj [("flow", toJson f), ("funded", toJson f.funded),
        ("paid", toJson f.paid), ("output", observe t state)]
    rows := rows.push (Json.mkObj [("slot", toJson t), ("action", toJson a),
      ("input", before), ("result", result)])
    if result == Json.null then break
    previous := t
  return Json.arr rows

def main (args : List String) : IO Unit := do
  if args == ["--examples"] then
    for input in examples do IO.println (toJson input).compress
  else
    unless args.isEmpty do throw (IO.userError "expected stdin or --examples")
    let raw ← (← IO.getStdin).readToEnd
    let result ← IO.ofExcept (Json.parse raw >>= fromJson? >>= execute)
    IO.println result.compress
