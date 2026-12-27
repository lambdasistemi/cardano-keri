import CardanoKeri.ApplicationSpendRefusals
import CardanoKeri.CheckpointSuspensionScenarios

/-! The named observations of the spend mutants: which actions each machine spends a checkpoint
for. Every other row of the ledger is a premise of a structure no computation reads, and only its
theorems judge it. -/
namespace CardanoKeri.Application.Custody.SpendRefusals
open Checkpoint

private def rotationAt : Suspension.Rotation := ⟨2, 20⟩
private def evidence : Commitment := Suspension.Scenarios.conviction

def checks : List (String × Bool) := [
  ("rotateRealized", (Action.rotate 1 .keep 2).realizedBySpend),
  ("freezeRealized", (Action.freeze 2 2).realizedBySpend),
  ("topUpRealized", (Action.topUp 2).realizedBySpend),
  ("convictRealized", (Action.convict 2 evidence).realizedBySpend),
  ("registrationNotRealized", !(Action.register 2 2).realizedBySpend),
  ("poisonNotRealized", !Action.poison.realizedBySpend),
  ("suspended_rotateRealized", (Suspension.SAction.base (.rotate 1 .keep 2)).realizedBySpend),
  ("suspended_freezeRealized", (Suspension.SAction.base (.freeze 2 2)).realizedBySpend),
  ("suspended_topUpRealized", (Suspension.SAction.base (.topUp 2)).realizedBySpend),
  ("suspended_convictRealized", (Suspension.SAction.base (.convict 2 evidence)).realizedBySpend),
  ("suspended_suspendRealized", (Suspension.SAction.suspend rotationAt 2).realizedBySpend),
  ("suspended_settleRealized", Suspension.SAction.settle.realizedBySpend),
  ("suspended_refuteRealized", (Suspension.SAction.refute rotationAt 2).realizedBySpend),
  ("suspended_refuteEarlierRealized",
    (Suspension.SAction.refuteEarlier rotationAt 2).realizedBySpend),
  ("suspended_liftRealized", (Suspension.SAction.lift rotationAt 2).realizedBySpend),
  ("suspended_registrationNotRealized",
    !(Suspension.SAction.base (.register 2 2)).realizedBySpend),
  ("suspended_poisonNotRealized", !(Suspension.SAction.base .poison).realizedBySpend)]

#eval checks.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Application.Custody.SpendRefusals
