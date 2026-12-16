import CardanoKeri.CheckpointSuspensionScenarios

open CardanoKeri.Checkpoint.Suspension.Scenarios

def main : IO Unit := do
  for (name, value) in checks do
    IO.println s!"PROBE {name} {value}"
