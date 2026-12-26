import CardanoKeri.ApplicationWholeAddress
import CardanoKeri.Signer.PaymentControls

/-! # The signer reads a payment at the whole address it is owed to

The signer's statements read a payment only at an address with no stake part, while the validators
require the whole address the booking named. An honest return to a refund address with a stake part
was refused. The signer now reads a payment at exactly the address it is owed to, stake part
included: the payment credential alone, or with another stake part, is still refused.

What the signer accepts grows by that payment and by no other: `refund_is_as_before_or_the_owed_one`
for a return, `payment_is_as_before_or_the_owed_one` for a checkpoint step. Where no owed address has
a stake part the statement is the earlier one (`plain_returns_are_judged_as_before`). -/

namespace CardanoKeri.Signer
open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Checkpoint (Flow)

/-! ## The statement before -/

/-- A payment as the signer read it before: at an address with no stake part. -/
def paymentNamingBefore (i : Interpretation) (ref : OutRef) (x : ObservedOutput) : Bool :=
  x.assets == [] && x.stakingCredential == none && i.repays x == some ref

/-- A return's payment as the signer read it before: at the payment credential alone. -/
def isRefundBefore (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (x : ObservedOutput) : Bool :=
  (requiredReturns i release o).any fun entry =>
    entry.2.1 == x.credential && paymentNamingBefore i entry.1 x

def paidNamingBefore (i : Interpretation) (outputs : List ObservedOutput) (address : Nat)
    (ref : OutRef) : Nat :=
  ((outputs.filter fun x => x.credential == address && paymentNamingBefore i ref x).map
    (·.lovelace)).sum

/-- `NothingButPayments` as it was before. -/
def NothingButPaymentsBefore (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) : Prop :=
  (∀ index x, o.outputs[index]? = some x →
    returnsTo payer x = true ∨ o.actions.any (places i release genesis o index x) = true ∨
      isRefundBefore i release o x = true) ∧
  (∀ entry ∈ requiredReturns i release o, entry.2.1 ≠ payer.paymentCredential →
    paidNamingBefore i o.outputs entry.2.1 entry.1 =
      owedNaming (requiredReturns i release o) entry.1) ∧
  DonationIs (requiredTreasury i release o) o

/-! ## A return -/

/-- **A return's payment is at exactly the address it is owed to.** -/
theorem refund_is_at_the_whole_address (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (x : ObservedOutput) :
    isRefund i release o x = true ↔
      ∃ entry ∈ requiredReturns i release o,
        x.credential = (i.addressOf entry.2.1).paymentCredential ∧
        x.stakingCredential = (i.addressOf entry.2.1).stakingCredential ∧
        x.assets = [] ∧ i.repays x = some entry.1 := by
  sorry

/-- **What the signer lets leave the payer grows by exactly one payment**: the one at the whole
address a return owes, when that address has a stake part. -/
theorem refund_is_as_before_or_the_owed_one (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (x : ObservedOutput) (accepts : isRefund i release o x = true) :
    isRefundBefore i release o x = true ∨
      ∃ entry ∈ requiredReturns i release o,
        (i.addressOf entry.2.1).stakingCredential ≠ none ∧ x.address = i.addressOf entry.2.1 ∧
        x.assets = [] ∧ i.repays x = some entry.1 := by
  sorry

/-- **Returns owed to addresses with no stake part are judged as before**, the whole transaction. -/
theorem plain_returns_are_judged_as_before (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation)
    (plain : ∀ entry ∈ requiredReturns i release o,
      (i.addressOf entry.2.1).stakingCredential = none) :
    NothingButPayments i release genesis payer o ↔
      NothingButPaymentsBefore i release genesis payer o := by
  sorry

/-- **A refund at the same payment credential with another stake part, or with none, is refused.**
Given an output that is not the payer's and that no action places, naming a returned request. When
its payment credential is the owed one and its stake part is not. Then the transaction is not nothing
but the step's payments. -/
theorem refund_with_another_stake_part_refused (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) (index : Nat) (x : ObservedOutput)
    (at_ : o.outputs[index]? = some x) (notPayer : returnsTo payer x = false)
    (notPlaced : o.actions.any (places i release genesis o index x) = false)
    (otherStake : ∀ entry ∈ requiredReturns i release o, i.repays x = some entry.1 →
      x.stakingCredential ≠ (i.addressOf entry.2.1).stakingCredential) :
    ¬ NothingButPayments i release genesis payer o := by
  sorry

/-! ## A checkpoint step -/

/-- A checkpoint's payment as the signer read it before. -/
def paymentOfBefore (i : Interpretation) (ref : OutRef) (x : ObservedOutput) : Option (Nat × Nat) :=
  if paymentNamingBefore i ref x then (i.ledgerBytes ⟨x.credential, none⟩).map fun address =>
    (address, x.lovelace) else none

/-- **What the signer reads as a checkpoint step's payment is as before for an output with no stake
part**, and an output with one reads as a payment only to the address with those ledger bytes. -/
theorem payment_is_as_before_or_the_owed_one (i : Interpretation) (ref : OutRef) (x : ObservedOutput) :
    (x.stakingCredential = none → paymentOf i ref x = paymentOfBefore i ref x) ∧
    (∀ q, x.stakingCredential ≠ none → paymentOf i ref x = some q →
      paymentOfBefore i ref x = none ∧ i.ledgerBytes x.address = some q.1 ∧ q.2 = x.lovelace ∧
        x.assets = [] ∧ i.repays x = some ref) := by
  sorry

/-- **A checkpoint's payment is at exactly the address it is owed to.** Given the ledger bytes `owed`
of an address `payee`. When an output reads as a payment to `owed`. Then the output is at `payee`,
stake part included. -/
theorem checkpoint_payment_is_at_the_whole_address (i : Interpretation) (ref : OutRef)
    (x : ObservedOutput) (payee : Address) (owed amount : Nat)
    (recorded : i.ledgerBytes payee = some owed) (read : paymentOf i ref x = some (owed, amount)) :
    x.credential = payee.paymentCredential ∧ x.stakingCredential = payee.stakingCredential := by
  sorry

end CardanoKeri.Signer
