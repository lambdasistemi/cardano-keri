import CardanoKeri.CheckpointEarlierRefutationWitnesses

/-! The named observations of the earlier-refutation mutants. Each is the
executable instance of the theorem its ledger row names. -/
namespace CardanoKeri.Checkpoint.EarlierRefutation.Witnesses
open Checkpoint Checkpoint.Suspension
open Checkpoint.Suspension.Scenarios (p first second tip moved)

def checks : List (String × Bool) := [
  ("chainCheck", Suspension.replay p (chainSide reuse) 0 (.ordinary .absent) attack ==
    some (.claimed tip bet)),
  ("reusedRefuted", stepFn p (chainSide reuse) (.refuteEarlier first 2) 3 (.claimed tip bet) ==
    some (refutedFlow 2, .ordinary (.present moved))),
  ("upperBound",
    stepFn p (evidence 21 2 1 true true) (.refuteEarlier sibling 2) 3
      (.claimed tip honestClaim) == none &&
    stepFn p (evidence 40 4 1 true true) (.refuteEarlier second 2) 3
      (.claimed tip honestClaim) == none),
  ("control", (present (evidence 10 1 1 true true) forked 3).isSome),
  ("commitment", present (evidence 10 1 1 false true) forked 3 == none),
  ("signature", present (evidence 10 1 1 true false) forked 3 == none),
  ("digest", present (evidence 11 1 1 true true) forked 3 == none),
  ("receiptTime", present (evidence 10 1 9 true true) forked 8 == none &&
    (present (evidence 10 1 9 true true) forked 9).isSome),
  ("payment", present (evidence 10 1 1 true true) forked 3 ==
    some (refutedFlow 2, .ordinary (.present { moved with sn := 1 }))),
  ("suspendedRefused",
    stepFn p (chainSide reuse) (.refuteEarlier first 2) 9 (.suspended tip second) == none)]

#eval checks.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Checkpoint.EarlierRefutation.Witnesses
