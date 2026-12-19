import CardanoKeri.CheckpointSuspensionDatumVectors

/-! The claimed and suspended checkpoint datums. No arguments: print the vector
table derived by the Lean. `--check FILE`: verify every committed row against
the readers, require every changed field to fail and every node of every
accepted datum changed in kind to be refused. -/
open CardanoKeri.CheckpointSuspensionDatum.Vectors

def main (args : List String) : IO Unit := do
  match args with
  | [] => IO.println (← IO.ofExcept table).pretty
  | ["--check", path] =>
    let j ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile path))
    let (accepted, refused, fields, kinds) ← IO.ofExcept (checkTable j)
    IO.println s!"PASS checkpoint suspension datum vectors: accepted={accepted} refused={refused} field-controls={fields} kind-controls={kinds}"
  | _ => throw (IO.userError "usage: CheckpointSuspensionDatumDriver [--check FILE]")
