import CardanoKeri.CheckpointSuspensionScenarios

/-! Transition rows of the suspended checkpoint machine: one JSON object per
line, on the inputs of the suspension stories. Every expected value (the flow,
the next state, the held amounts, the reads) is computed by `stepFn`, `replay`
and the consumers' predicates; the rows only choose the inputs.

The first row carries the parameters. A `step` row attempts one action on the
state its history replays to, and `result` is `null` when the machine refuses
it. A step that advances also says in `confirmed`
the number it advances to and the digest of the confirmation its scenario has at
that number, or null when the scenario has none. A `read` row observes the state at a slot. A `joint` row evaluates the
receipt reading on its own. A `replay` row says whether a whole history is
accepted.

The run fails when a story check has no row, when a row names no story check,
or when a history that a row starts from is refused. -/
open Lean (Json ToJson toJson)
open CardanoKeri.Checkpoint
open CardanoKeri.Checkpoint.Suspension
open CardanoKeri.Checkpoint.Suspension.Scenarios

deriving instance Lean.ToJson for Rotation
deriving instance Lean.ToJson for Claim
deriving instance Lean.ToJson for SAction
deriving instance Lean.ToJson for SState
deriving instance Lean.ToJson for SFlow

inductive Spec where
  | step (table : EvidenceTable) (history : History) (slot : Slot) (action : SAction)
  | read (table : EvidenceTable) (history : History) (slot : Slot)
  | joint (table : EvidenceTable) (slot : Slot) (live : Live) (rotation : Rotation)
  | replay (table : EvidenceTable) (history : History)

def refutedSpecs (action : SAction) (slot : Slot) : List Spec :=
  let after := claimed ++ [(slot, action)]
  [.step healthy claimed slot action,
   .step healthy after 10 .settle,
   .read healthy (after ++ [(11, .suspend second 4), (14, .settle)]) 14]

def clockSpecs (action : SAction) : List Spec :=
  [.joint late 8 tip first, .joint late 9 tip first,
   .step late claimed 8 action, .step late claimed 9 action]

def rotate2 (payee : Addr) : SAction := .base (.rotate 2 .keep payee)

def specs : List (String × Spec) :=
  let rows (name : String) (xs : List Spec) := xs.map (name, ·)
  rows "convictedWhileClaimed" [
    .step healthy emptyClaim 5 (convictAt 5).2, .step healthy advanced 5 (convictAt 5).2,
    .read healthy (emptyClaim ++ [convictAt 5]) 5,
    .step healthy emptyClaim 4 (convictAt 4).2, .step healthy advanced 4 (convictAt 4).2] ++
  rows "convictionInstance" [
    .step healthy (emptyClaim ++ [(3, .base (.topUp 3))]) 5 (convictAt 5).2] ++
  rows "base" [
    .step healthy [] 0 (.base (.register 6 2)), .step healthy booked 1 (rotate2 2),
    .step late booked 8 (rotate2 2)] ++
  rows "open" [
    .step missing booked 2 (.suspend first 4), .step healthy claimed 3 (.suspend first 2),
    .step healthy booked 2 (.suspend first 4), .step healthy settled 7 (.suspend first 2),
    .step healthy frozen 4 (.suspend second 4)] ++
  rows "oldPosition" [.step { permissive := true } booked 2 (.suspend ⟨0, 0⟩ 4)] ++
  rows "unsigned" [.step { signature := false } booked 2 (.suspend first 4)] ++
  rows "uncommitted" [.step { commitment := false } booked 2 (.suspend first 4)] ++
  rows "followingUnread" [.step { following := false } booked 2 (.suspend first 4)] ++
  rows "reusedKeysRefutation" [
    .step reusedKeys booked 2 (.suspend second 4),
    .step reusedKeys reusedClaim 3 (.refute second 2),
    .step reusedKeys reusedClaim 3 (.base (.rotate 4 .keep 2)),
    .step reusedKeys reusedClaim 3 (.refute first 2),
    .step reusedKeys reusedClaim 8 (.refute first 2),
    .step reusedKeys (reusedClaim ++ [(3, .refute first 2)]) 10 .settle,
    .read reusedKeys (reusedClaim ++ [(3, .refute first 2), (4, .suspend second 4),
      (7, .settle)]) 7] ++
  rows "reusedKeysRefused" [
    .step { reused := true, receipts := none } reusedClaim 9 (.refute first 2),
    .step { reused := true, receipts := some 9 } reusedClaim 8 (.refute first 2),
    .step { reused := true, receipts := some 9 } reusedClaim 9 (.refute first 2),
    .step { reused := true, digest := 21 } reusedClaim 3 (.refute first 2),
    .step { reused := true, mint := false } reusedClaim 9 (.refute first 2),
    .step reusedKeys reusedClaim 3 (.refute second 2),
    .step healthy claimed 3 (.refute rival 2),
    .step reusedKeys booked 3 (.refute first 2),
    .step reusedKeys (reusedClaim ++ [(5, .settle)]) 6 (.refute first 2),
    -- After settlement the unclaimed rotation serves no other action either.
    .step reusedKeys (reusedClaim ++ [(5, .settle)]) 6 (rotate2 2),
    .step reusedKeys (reusedClaim ++ [(5, .settle)]) 6 (.lift first 2),
    .step reusedKeys (reusedClaim ++ [(5, .settle)]) 6 (.lift second 2),
    -- Refused at the tip's number; a confirmed rotation past the claimed one refutes.
    .step { permissive := true } claimed 3 (.refute ⟨0, 20⟩ 2),
    .step { permissive := true } claimed 3 (.refute ⟨3, 30⟩ 2),
    -- Without its quorum the rotation at 2 leaves the reused claim to settle.
    .step { reused := true, receipts := none } reusedClaim 5 .settle,
    -- A confirmed sibling at the claimed number refutes it.
    .step { digest := 21 } claimed 3 (.refute rival 2),
    -- An unsigned and an uncommitted rotation, everything else valid.
    .step { reused := true, digest := 11 } reusedClaim 3 (.refute unsignedAtOne 2),
    .step { reused := true, digest := 12 } reusedClaim 3 (.refute uncommittedAtOne 2)] ++
  rows "reusedKeysRefutation" [
    .step { reused := true, digest := 10 } reusedClaim 3 (.refute forkAtOne 2),
    -- A colluding quorum receipts a fork below an honest claim: it takes the
    -- stake, by a refutation or by an advance.
    .step { digest := 10 } claimed 3 (.refute forkAtOne 2),
    .step { digest := 10 } claimed 3 (.base (.rotate 1 .keep 2)),
    .step { digest := 10 } booked 3 (.base (.rotate 1 .keep 2))] ++
  rows "reusedKeysSelfRefutation" [
    .step reusedKeys reusedClaim 3 (.refute first 4),
    .step reusedKeys booked 3 (rotate2 4)] ++
  rows "stake" [.read healthy claimed 2] ++
  rows "keys" [
    .read healthy booked 0, .read healthy booked 1, .read healthy claimed 2,
    .read healthy settled 5, .read healthy frozen 4,
    .read healthy (claimed ++ [(3, .base .poison)]) 3] ++
  rows "forgedSuspensionNeverSettles" (refutedSpecs (.refute first 2) 3) ++
  rows "lateRefutation" (refutedSpecs (.refute first 2) 8) ++
  rows "advanceRefutes" (refutedSpecs (rotate2 2) 5 ++ [
    .step healthy claimed 3 (.base (.rotate 2 .deposit 2)),
    .step { deposit := true } claimed 3 (.base (.rotate 2 .deposit 2))]) ++
  rows "selfRefutation" [
    .step healthy claimed 3 (.refute first 4), .step healthy claimed 3 (rotate2 4),
    .step healthy booked 3 (rotate2 4)] ++
  rows "anyNumberAdvance" [
    .step healthy claimed 3 (.base (.rotate 3 .keep 2)),
    .step { digest := 21 } claimed 3 (rotate2 2)] ++
  rows "wrongAdvance" [
    .step { permissive := true } claimed 3 (.base (.rotate 0 .keep 2)),
    .step missing claimed 9 (rotate2 2), .step { mint := false } claimed 9 (rotate2 2),
    .step healthy claimed 3 (.base (.rotate 5 .keep 2))] ++
  rows "wrongRefutation" [
    .step healthy claimed 3 (.refute rival 2), .step { digest := 21 } claimed 3 (.refute first 2),
    .step missing claimed 9 (.refute first 2), .step { mint := false } claimed 9 (.refute first 2)] ++
  rows "maturity" [
    .step missing claimed 4 .settle, .step missing claimed 5 .settle,
    .step healthy claimed 8 .settle, .step healthy settled 8 .settle] ++
  rows "settledValue" [.read missing settled 5] ++
  rows "confirmed" [
    .joint late 8 tip first, .joint late 9 tip first, .joint late 10 tip first,
    .joint late 10 tip rival, .joint { mint := false } 10 tip first] ++
  rows "lateLift" [
    .step late settled 8 (.lift first 3), .step late settled 9 (.lift first 3),
    .read late (settled ++ [(9, .lift first 3)]) 9] ++
  rows "wrongPhase" [
    .step healthy booked 6 .settle, .step healthy claimed 3 (.lift first 2),
    .step healthy settled 7 (.refute first 3)] ++
  rows "wrongLift" [
    .step { digest := 21 } settled 8 (.lift rival 3), .step healthy settled 8 (.lift rival 3),
    .step { digest := 21 } settled 8 (.lift first 3), .step missing settled 9 (.lift first 3)] ++
  rows "emptyPool" [
    .step healthy emptyClaim 3 (.refute second 2), .step healthy emptyClaim 5 .settle,
    .step healthy emptySettled 8 (.lift second 3)] ++
  rows "reserved" [
    .step healthy emptyClaim 3 (.base (.freeze 4 2)),
    .step healthy emptySettled 7 (.base (.freeze 4 2)),
    .step healthy emptySettled 7 (.base (.rotate 4 .keep 2))] ++
  rows "noReopen" [
    .step healthy (claimed ++ [(3, .refute first 2)]) 5 .settle,
    .step healthy (claimed ++ [(3, rotate2 2)]) 5 .settle] ++
  rows "refuteClock" (clockSpecs (.refute first 2)) ++
  rows "advanceClock" (clockSpecs (rotate2 2)) ++
  rows "topUpAmount" [
    .step healthy claimed 3 (.base (.topUp 1)), .step healthy claimed 3 (.base (.topUp 2))] ++
  rows "maintenance" [
    .step healthy claimed 3 (.base (.topUp 3)),
    .step healthy (claimed ++ [(3, .base (.topUp 3))]) 4 (.base .poison),
    .step healthy settled 6 (.base .poison),
    .step healthy (settled ++ [(6, .base .poison)]) 7 (.base (.topUp 3))] ++
  rows "duplicity" [.step healthy emptySettled 6 (.base (.convict 7 conviction))] ++
  rows "ordered" [
    .replay healthy (claimed ++ [(1, .refute first 2)]),
    .replay healthy (claimed ++ [(2, .refute first 2)])] ++
  rows "balance" [
    .step healthy booked 2 (.suspend first 4), .step healthy claimed 3 (.refute first 2),
    .step reusedKeys reusedClaim 3 (.refute first 2),
    .step missing claimed 5 .settle, .step late settled 9 (.lift first 3),
    .step healthy emptySettled 6 (.base (.convict 7 conviction)),
    .step healthy emptyClaim 5 (.base (.convict 7 conviction))]

def parameters : Json := Json.mkObj [
  ("kind", Json.str "parameters"), ("D", toJson p.base.D), ("B", toJson p.base.B),
  ("P", toJson p.base.P), ("W", toJson p.base.W), ("window", toJson p.window),
  ("stake", toJson p.stake), ("treasuryAmount", toJson p.treasuryAmount)]

def observed (t : Slot) (s : SState) : List (String × Json) := [
  ("state", toJson s), ("held", toJson (s.held p)), ("stake", toJson s.stakeHeld),
  ("bond", toJson (s.bHeld p)), ("keys", toJson (consumableKeys p t s)),
  ("anchors", toJson (consumableAnchors p t s))]

def started (check : String) (table : EvidenceTable) (history : History) :
    Except String SState :=
  match run table history with
  | some s => pure s
  | none => throw s!"{check}: the history of a row is refused"

/-- The confirmation the scenario has at the number an advance goes to. -/
def confirmed (table : EvidenceTable) (s : SState) : SAction → List (String × Json)
  | .base (.rotate target _ _) =>
      let digest : Option Nat := match s.withoutClaim with
        | .checkpointLive l => (table.read.confirmation l.epoch l.sn target).map Prod.fst
        | _ => none
      [("confirmed", Json.mkObj [("sn", toJson target), ("digest", toJson digest)])]
  | _ => []

def row (check : String) : Spec → Except String Json
  | .step table history slot action => do
      let s ← started check table history
      let result := match stepFn p table.read action slot s with
        | none => Json.null
        | some (flow, next) => Json.mkObj
            ([("flow", toJson flow), ("funded", toJson flow.funded), ("paid", toJson flow.paid)]
              ++ observed slot next)
      pure <| Json.mkObj
        ([("kind", Json.str "step"), ("check", toJson check), ("evidence", toJson table),
          ("history", toJson history), ("slot", toJson slot), ("action", toJson action),
          ("result", result)] ++ confirmed table s action ++ observed slot s)
  | .read table history slot => do
      let s ← started check table history
      pure <| Json.mkObj
        ([("kind", Json.str "read"), ("check", toJson check), ("evidence", toJson table),
          ("history", toJson history), ("slot", toJson slot)] ++ observed slot s)
  | .joint table slot live rotation =>
      pure <| Json.mkObj
        [("kind", Json.str "joint"), ("check", toJson check), ("evidence", toJson table),
         ("slot", toJson slot), ("live", toJson live), ("rotation", toJson rotation),
         ("holds", toJson (table.read.jointBy slot live rotation))]
  | .replay table history =>
      pure <| Json.mkObj
        [("kind", Json.str "replay"), ("check", toJson check), ("evidence", toJson table),
         ("history", toJson history), ("accepted", toJson (run table history).isSome)]

def coverage : Except String Unit := do
  let named := specs.map Prod.fst
  let stories := checks.map Prod.fst
  for name in stories do
    unless named.contains name do throw s!"story check without a row: {name}"
  for name in named do
    unless stories.contains name do throw s!"row without a story check: {name}"

def main (args : List String) : IO Unit := do
  unless args.isEmpty do throw (IO.userError "usage: CheckpointSuspensionDriver")
  IO.ofExcept coverage
  IO.println parameters.compress
  for (check, spec) in specs do
    IO.println (← IO.ofExcept (row check spec)).compress
