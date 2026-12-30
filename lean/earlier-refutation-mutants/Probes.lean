import CardanoKeri.CheckpointSuspensionWitnesses

/-! The named observations of the earlier-refutation mutants. Each is the
executable instance of the theorem its ledger row names. -/
namespace CardanoKeri.Checkpoint.Suspension.Witnesses
open Checkpoint Checkpoint.Suspension
open Checkpoint.Suspension.Scenarios (p first second tip moved)

def checks : List (String × Bool) := [
  ("chainCheck", replay p reuse 0 (.base .keyUnknown) attack == some (.checkpointClaimed tip bet)),
  ("reusedRefuted", stepFn p reuse (.refuteEarlier first 2) 3 (.checkpointClaimed tip bet) ==
    some (refutedFlow 2, .base (.checkpointLive moved))),
  ("upperBound",
    stepFn p (evidence 21 2 1 true true) (.refuteEarlier sibling 2) 3
      (.checkpointClaimed tip honestClaim) == none &&
    stepFn p (evidence 40 4 1 true true) (.refuteEarlier second 2) 3
      (.checkpointClaimed tip honestClaim) == none),
  ("control", (present (evidence 10 1 1 true true) forked 3).isSome),
  ("commitment", present (evidence 10 1 1 false true) forked 3 == none),
  ("signature", present (evidence 10 1 1 true false) forked 3 == none),
  ("digest", present (evidence 11 1 1 true true) forked 3 == none),
  ("receiptTime", present (evidence 10 1 9 true true) forked 8 == none &&
    (present (evidence 10 1 9 true true) forked 9).isSome),
  ("payment", present (evidence 10 1 1 true true) forked 3 ==
    some (refutedFlow 2, .base (.checkpointLive { moved with sn := 1 }))),
  ("suspendedRefused",
    stepFn p reuse (.refuteEarlier first 2) 9 (.checkpointSuspended tip second) == none)]

#eval checks.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Checkpoint.Suspension.Witnesses
