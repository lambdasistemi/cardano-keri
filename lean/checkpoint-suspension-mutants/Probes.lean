import CardanoKeri.CheckpointSuspensionScenarios

/-! One line per story check, each observed on its own. -/
open CardanoKeri.Checkpoint.Suspension.Scenarios

#eval checks.forM fun (name, value) => IO.println s!"PROBE {name} {value}"
