import CardanoKeri.JointWitnessInstallation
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

private def run (faults : Nat) (rows : EvidenceTable) (rotations : List Command) : Except String EventHistory := do
  let cmds := (← registrationCommand) :: rotations
  let machine ← cmds.foldlM (fun m cmd => do
    let (next, _, _) ← execute m p (evidenceFor rows) cmd
    pure next) (Machine.init deployment ⟨faults⟩)
  let some history := machine.certified.state.writers 11 | throw "missing-installed-writer"
  return history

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
-- A fully receipted five-witness inception registers through the public certificate at F=2.
#guard (run 2 (table [] []) []).toOption ==
  some (.inception (signed (event 0 .inception 5 [] []) [11] pool) pool)
-- Complete funded registration, full handover, second rotation and installed tip.
#guard (run 1 (table [10, 11, 12, 13, 20] [20, 21, 22]) [rotatedCommand, rotatedAgainCommand]).toOption.map EventHistory.epoch == some 2
#guard match run 1 (table [10, 11, 12, 13, 20] [20, 21]) [rotatedCommand, rotatedAgainCommand] with
  | .error "checkpoint-rotation-writer-mismatch" => true | _ => false
-- The same economic transaction, same receipts, different creation choice.
#guard (run 0 (table [10, 11, 12, 20] []) [rotatedCommand]).toOption.map EventHistory.epoch == some 1
#guard match run 1 (table [10, 11, 12, 20] []) [rotatedCommand] with
  | .error "checkpoint-rotation-writer-mismatch" => true | _ => false

section FundedTrace

private def reg : Registry := ⟨Examples.deployment, ⟨1⟩⟩
private def icp := signed (event 0 .inception 5 [] []) [11] pool
private def handover := signed (event 1 .rotation 1 pool [20, 21, 22]) [11] [10, 11, 12, 13, 20]
private def second := signed (event 2 .rotation 1 [] []) [11] [20, 21, 22]
private def ledger (aid : AID) : Env :=
  let base := Examples.env aid
  { base with
    inceptionOpening := { base.inceptionOpening with
      decodeEvidence := fun bytes => if bytes == [1] then some ⟨icp, pool⟩ else none }
    rotationWriter := fun subject epoch sn target =>
      if subject != 11 then none
      else if epoch == 0 && sn == 0 && target == 1 then some handover
      else if epoch == 1 && sn == 1 && target == 2 then some second
      else none }

private def origin := { Examples.origin with inception := .inception icp pool }

private def registrationInputs :=
  LedgerInputs.register (r := reg) (p := Examples.p) (env := ledger) (aid := 11)
    icp pool 1 42 5 _ _ Examples.registrationReceipt CardanoKeri.Registry.Examples.registration origin
    (by decide) Examples.delivered_origin (Step.register 1 42 5 (by decide)) (by decide) rfl

private def firstInputs :=
  LedgerInputs.rotate registrationInputs handover Examples.live 3 6 .keep _ _ rfl
    (Step.rotateKeepPaid 3 1 6 (by decide) (by decide) (by decide)) (by decide)

private def secondInputs :=
  LedgerInputs.rotate firstInputs second Examples.rotatedLive 4 7 .keep _ _ rfl
    (Step.rotateKeepPaid 4 2 7 (by decide) (by decide) (by decide)) (by decide)

/-- Given an executed funded fold and two paid rotations, applying the general
converse constructs all three actual edges and installs the complete history. -/
theorem funded_handover_installs_second_writer :
    let h := EventHistory.rotation (.rotation (.inception icp pool) handover) second
    ∃ edges s, SystemHistory Examples.p ledger reg.deployment edges s ∧ edges.length = 3 ∧
      SysReach Examples.p ledger s ∧ s.witnessProfile = .joint reg.policy ∧ s.writers 11 = some h := by
  obtain ⟨path, reach, _, policy, stored⟩ :=
    (connected_installation_iff secondInputs).mp (by decide)
  exact ⟨_, _, path, rfl, reach, policy, stored⟩

end FundedTrace
end CardanoKeri.JointWitnessRotation
