import CardanoKeri.CheckpointSuspension.Scenarios

open CardanoKeri.CheckpointSuspension.Scenarios

def main : IO Unit := do
  for (name, value) in checks do
    IO.println s!"PROBE {name} {value}"
