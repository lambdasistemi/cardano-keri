import CardanoKeri.ApplicationGoals
import CardanoKeri.RefundCompositionExample

/-! # A return is paid at the whole address its request names

The application validator counts an output toward a return's payment only when the output's whole
address is the refund address of the request (`output.address == address`, `paid_to_naming`,
`onchain/lib/cardano_keri/application/spend.ak`): the payment credential and the stake part. A
payment to the same payment credential with another stake part, or with none, is not counted, and
the return is refused. A Plutus address carries no network, so the validator compares none here;
the ledger refuses an output that names another network. -/

namespace CardanoKeri.Application
open Singular SingularApplicationHeld

/-- **An output the check counts is at the whole address, and names the request.** -/
theorem counted_payment_is_at_the_whole_address (i : Interpretation) (x : ObservedOutput)
    (refundAddress : Nat) (ref : OutRef) (holds : 0 < x.lovelace) :
    0 < paidToNaming i [x] refundAddress ref ↔
      x.credential = (i.addressOf refundAddress).paymentCredential ∧
      x.stakingCredential = (i.addressOf refundAddress).stakingCredential ∧
      i.repays x = some ref := by
  sorry

/-- **A return that pays its refund at another address is refused.**
Given a transaction that returns a request which owes its refund address something.
When no output that names the request is at the whole address the request names: each is at another
payment credential, or at the same one with another stake part or with none.
Then the application refuses the transaction. -/
theorem return_paid_at_another_whole_address_refused (i : Interpretation) (env : Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (o : Observation) (ref : OutRef) (refundAddress owed : Nat)
    (returned : (ref, refundAddress, owed) ∈ requiredReturns i release o) (owes : 0 < owed)
    (elsewhere : ∀ x ∈ o.outputs, i.repays x = some ref →
      x.credential ≠ (i.addressOf refundAddress).paymentCredential ∨
      x.stakingCredential ≠ (i.addressOf refundAddress).stakingCredential) :
    accepted i env rp cp release o = false := by
  sorry

/-- **A refund address with no stake part is paid at its payment credential with no stake part.**
What the check counts for it is what it counted before the stake part was read, less the outputs
that carry one. -/
theorem plain_refund_address_counts_plain_outputs (i : Interpretation) (outputs : List ObservedOutput)
    (refundAddress : Nat) (ref : OutRef)
    (plain : (i.addressOf refundAddress).stakingCredential = none) :
    paidToNaming i outputs refundAddress ref =
      ((outputs.filter fun x => x.credential == refundAddress && x.stakingCredential == none &&
        i.repays x == some ref).map (·.lovelace)).sum := by
  sorry

/-- **The address a checkpoint records is one whole address.** Two addresses with the ledger bytes a
checkpoint records are the same payment credential with the same stake part. This is the law a
payment of a checkpoint step rests on (`Custody.paidToAddressNaming`, `refund.ledger_bytes`). -/
theorem recorded_address_is_one_whole_address (i : Interpretation) (refundAddress : Nat)
    (x : ObservedOutput) (recorded : CardanoKeri.Checkpoint.Addr)
    (books : i.refundTo refundAddress = some recorded) :
    i.ledgerBytes x.address = some recorded ↔ x.address = i.addressOf refundAddress := by
  sorry

end CardanoKeri.Application
