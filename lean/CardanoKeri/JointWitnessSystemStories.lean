import CardanoKeri.JointWitnessRotation
import CardanoKeri.CheckpointLifecycleExamples
import CardanoKeri.CheckpointSystemFixtures

namespace CardanoKeri.JointWitnessRotation
open Duplicity Checkpoint Checkpoint.SystemWire Checkpoint.SystemFixtures

private def pool := [10, 11, 12, 13, 14]
private def event (sn : Nat) (kind : EventKind) (tally : Nat) (cuts adds : List Nat) : Content :=
  { (writerFixture 11 sn kind).event with witnessThreshold := tally, cuts, adds }

private def table (firstReceipts secondReceipts : List Nat) : EvidenceTable :=
  let inception := event 0 .inception 5 [] []
  let first := event 1 .rotation 1 pool [20, 21, 22]
  let second := event 2 .rotation 1 [] []
  [(11, { evidence with writers := {
    inceptions := [⟨11, 711, signed inception [11] pool, pool⟩]
    rotations := [⟨11, 0, 0, signed first [11] firstReceipts⟩,
                  ⟨11, 1, 1, signed second [11] secondReceipts⟩] } })]

private def run (faults : Nat) (rows : EvidenceTable) (rotations : List Command) : Except String Nat := do
  let cmds := (← registrationCommand) :: rotations
  let machine ← cmds.foldlM (fun m cmd => do
    let (next, _, _) ← execute m p (evidenceFor rows) cmd
    pure next) (Machine.init deployment ⟨faults⟩)
  let some history := machine.certified.state.writers 11 | throw "missing-installed-writer"
  return history.epoch

/-- At the original deployment-21 fixture, opening the same booked datum in
the new system refuses installation and replay also refuses the old rotation. -/
theorem deployment_21_witnessless_trace_refused :
    let r : Registry := ⟨Examples.deployment, ⟨1⟩⟩
    let s := Sys.init r.deployment (.joint r.policy)
    s.initialHistory (Examples.env 11) 11 (some 777) = none ∧
      (replay r 11 (.rotation Examples.origin.inception (writerFixture 11 1 .rotation))).isNone := by decide

-- The old registration and rotation certificate sequence at deployment 21
-- stops at the witnessless inception in the newly created registry.
#guard match run 1 byIdentifier [rotatedCommand] with | .error "checkpoint-inception-writer-mismatch" => true | _ => false
-- Complete funded registration, full handover, second rotation and installed tip.
#guard (run 1 (table [10, 11, 12, 13, 20] [20, 21, 22]) [rotatedCommand, rotatedAgainCommand]).toOption == some 2
#guard match run 1 (table [10, 11, 12, 13, 20] [20, 21]) [rotatedCommand, rotatedAgainCommand] with
  | .error "checkpoint-rotation-writer-mismatch" => true | _ => false
-- The same economic transaction, same receipts, different creation choice.
#guard (run 0 (table [10, 11, 12, 20] []) [rotatedCommand]).toOption == some 1
#guard match run 1 (table [10, 11, 12, 20] []) [rotatedCommand] with
  | .error "checkpoint-rotation-writer-mismatch" => true | _ => false

end CardanoKeri.JointWitnessRotation
