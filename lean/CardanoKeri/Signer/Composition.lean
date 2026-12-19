import CardanoKeri.Signer.Protection

/-! # What the signer reads as a payment is what the step counts as a payment

A step pays an address only through outputs that name the input the step spends: the application
counts a refund in `paidToNaming`, a checkpoint spend counts its flow in `paidToAddressNaming`
(`FlowPaid`, `SFlowPaid`). The signer's statements read a payment the same way
(`paymentNaming`): no token, no stake credential, exactly the repayment datum naming the spent
input. This module states that the two readings agree.

For each kind of payment the signer reads, the step's check that counts it:

| payment | read by the signer | counted by the step |
|---|---|---|
| the refund of a return | `isRefund`, `paidNaming` | `paidToNaming` in `moneyRouted` |
| the refund, hunter and convictor payments of a checkpoint spend | `flowPayments`, `paymentOf` | `paidToAddressNaming` in `FlowPaid` |
| the settlement of a claim and the stake a claim or its conviction returns | `sflowPayments`, `paymentOf` | `paidToAddressNaming` in `SFlowPaid` |

Every theorem here is about what the signer's payment statement says of the outputs it lets leave
the payer, and about what the step's check counts. The step's own acceptance is a conjunct of the
signer's acceptance (`Acceptance.lean`): the lower bound on what is paid comes from it, the upper
bound from the signer's statement. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint
open CardanoKeri.Application.Custody

/-! ## The payments of the suspended machine

A spend of the suspended machine pays its flow's payments (refund, hunter, convictor: the
settlement of a claim is the hunter's payment of the freeze bond to the claimant) and returns a
stake (`stakeOut`). -/

/-- The payments a flow of the suspended machine owes, as address and amount. -/
def sflowPayments (flow : Suspension.SFlow) : List (Nat × Nat) :=
  Signer.flowPayments flow.base ++ (flow.stakeOut.map fun entry => (entry.1, entry.2)).toList

/-! ## What a payment is -/

/-- A payment of a return is at the address the return owes and names the request it spends; it
carries no token and no stake credential. -/
theorem isRefund_names_its_return (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (x : ObservedOutput) (refund : isRefund i release o x = true) :
    ∃ entry ∈ requiredReturns i release o,
      x.credential = entry.2.1 ∧ i.repays x = some entry.1 ∧ x.assets = [] ∧
        x.stakingCredential = none := by
  sorry

/-- A payment read for a checkpoint is at an address in the form the flow names it, holds the
amount the output holds, names the checkpoint, and carries no token and no stake credential. -/
theorem paymentOf_names_the_checkpoint (i : Interpretation) (ref : OutRef) (x : ObservedOutput)
    (q : Nat × Nat) (read : paymentOf i ref x = some q) :
    i.refundTo x.credential = some q.1 ∧ q.2 = x.lovelace ∧ i.repays x = some ref ∧
      x.assets = [] ∧ x.stakingCredential = none := by
  sorry

/-- An output that does not name the checkpoint, or carries a token or a stake credential, reads
as no payment. -/
theorem paymentOf_requires_the_tag (i : Interpretation) (ref : OutRef) (x : ObservedOutput)
    (untagged : paymentNaming i ref x = false) : paymentOf i ref x = none := by
  sorry

/-! ## The application's refunds -/

/-- **A refund the signer lets leave the payer is one the return's own check counts.** When the
signer's payment statement holds, every return whose refund address is not the payer's has what it
owes paid in payments naming its request, and those payments are among the outputs `moneyRouted`
counts for that request (`paidToNaming`). -/
theorem refund_payments_are_counted_by_the_return (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation)
    (holds : NothingButPayments i release genesis payer o) :
    ∀ entry ∈ requiredReturns i release o, entry.2.1 ≠ payer.paymentCredential →
      owedNaming (requiredReturns i release o) entry.1 ≤
        paidToNaming i o.outputs entry.2.1 entry.1 := by
  sorry

/-! ## The checkpoint spends' payments -/

/-- The signer's list of payments of an ordinary flow owes every address what the step's check
owes it. -/
theorem flowPayments_owe_what_the_flow_owes (flow : Checkpoint.Flow) (address : Checkpoint.Addr) :
    (((Signer.flowPayments flow).filter fun q => q.1 == address).map (·.2)).sum =
      Custody.flowOwed flow address := by
  sorry

/-- The signer's list of payments of a flow of the suspended machine owes every address what the
step's check owes it: the flow's payments and the stake it returns (`sflowOwed`). -/
theorem sflowPayments_owe_what_the_flow_owes (flow : Suspension.SFlow)
    (address : Checkpoint.Addr) :
    (((sflowPayments flow).filter fun q => q.1 == address).map (·.2)).sum =
      Custody.sflowOwed flow address := by
  sorry

/-- **Every output the signer lets leave the payer for a payment is one the step counts.** If
nothing is left unaccounted after the payer's outputs, the successor and the payments, then every
other output is a payment of the list, at that address and amount, naming the spent checkpoint, with
no token and no stake credential. -/
theorem payments_are_counted_by_the_spend (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation)
    (holds : unaccountedBy i ref payer isSuccessor payments o = []) :
    ∀ x ∈ o.outputs, returnsTo payer x = false → isSuccessor x = false →
      ∃ q ∈ payments, i.refundTo x.credential = some q.1 ∧ x.lovelace = q.2 ∧
        i.repays x = some ref ∧ x.assets = [] ∧ x.stakingCredential = none := by
  sorry

/-- **The payments the signer lets leave the payer are at most what the flow owes.** Whatever the
spend's outputs pay an address, in outputs that are neither the payer's nor the successor, the
flow owes it at least that much. The lower bound is the step's own `FlowPaid`. -/
theorem payments_are_at_most_owed (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation)
    (holds : unaccountedBy i ref payer isSuccessor payments o = []) (address : Nat) :
    (((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x &&
        i.refundTo x.credential == some address).map (·.lovelace)).sum) ≤
      (((payments.filter fun q => q.1 == address).map (·.2)).sum) := by
  sorry

/-- The checkpoint spend of an ordinary flow, stated for the signer's own statement. -/
theorem checkpoint_payments_are_counted (i : Interpretation) (release : PublishedRelease)
    (token : TokenId) (aid : AID) (payer : Address) (old : ObservedOutput) (flow : Flow)
    (state : Checkpoint.State) (o : Observation)
    (holds : CheckpointNothingButPayments i release token aid payer old flow state o) :
    ∀ x ∈ o.outputs, returnsTo payer x = false →
      successor i release token aid old state x = false →
      ∃ q ∈ Signer.flowPayments flow, i.refundTo x.credential = some q.1 ∧
        x.lovelace = q.2 ∧ i.repays x = some old.reference ∧ x.assets = [] ∧
        x.stakingCredential = none := by
  sorry

end CardanoKeri.Signer
