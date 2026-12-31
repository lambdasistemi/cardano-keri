import CardanoKeri.CheckpointSuspensionWitnesses

/-! The named observations of the refutation mutants. Each is the executable
instance of the theorem its ledger row names. -/
namespace CardanoKeri.Checkpoint.Suspension.Witnesses
open Checkpoint Checkpoint.Suspension
open Checkpoint.Suspension.Scenarios (p first second tip moved lastTip booked)

/-- The story of the forged claim at one of two numbers, Alice's and a lower one. -/
def forgedStory (forgery : Rotation) : Bool :=
  replay p stolen 0 (.base .keyUnknown)
      (booked ++ [(2, .suspend forgery 4), (3, .refute first 2),
        (3, .base (.rotate 4 .keep 2))]) == some (.base (.checkpointLive lastTip))

def checks : List (String × Bool) := [
  ("chainCheck", replay p reuse 0 (.base .keyUnknown) attack == some (.checkpointClaimed tip bet)),
  ("reusedRefuted", stepFn p reuse (.refute first 2) 3 (.checkpointClaimed tip bet) ==
    some (refutedFlow 2, .base (.checkpointLive moved))),
  ("forgedSibling", forgedStory sibling),
  ("forgedFork", forgedStory forked),
  ("forgedAdvance", replay p stolen 0 (.base .keyUnknown)
      (booked ++ [(2, .suspend forked 4), (3, .base (.rotate 2 .keep 2))]) ==
    some (.base (.checkpointLive moved))),
  ("oldKey", stepFn p abandoned (.lift forked 2) 9 (.checkpointSuspended tip first) == none),
  ("notLifted", stepFn p stolen (.lift first 2) 9 (.checkpointSuspended tip forked) == none),
  ("control", (present (evidence 10 1 1 true true) forked 3).isSome),
  ("commitment", present (evidence 10 1 1 false true) forked 3 == none),
  ("signature", present (evidence 10 1 1 true false) forked 3 == none),
  ("digest", present (evidence 11 1 1 true true) forked 3 == none),
  ("receiptTime", present (evidence 10 1 9 true true) forked 8 == none &&
    (present (evidence 10 1 9 true true) forked 9).isSome),
  ("payment", present (evidence 10 1 1 true true) forked 3 ==
    some (refutedFlow 2, .base (.checkpointLive { moved with sn := 1 }))),
  ("suspendedRefused",
    stepFn p reuse (.refute first 2) 9 (.checkpointSuspended tip second) == none)]

#eval checks.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Checkpoint.Suspension.Witnesses
