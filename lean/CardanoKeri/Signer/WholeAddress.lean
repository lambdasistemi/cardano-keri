import CardanoKeri.ApplicationWholeAddress
import CardanoKeri.ApplicationBookedHistory
import CardanoKeri.Signer.PaymentControls

/-! # The signer reads a payment at the whole address it is owed to

The signer's statements read a payment only at an address with no stake part, while the validators
require the whole address the booking named, so an honest return to a refund address with a stake part
was refused. The signer now reads a payment at exactly the address it is owed to, stake part included.

Two things changed with it, and both are compared here with the model as it was, on the signer's whole
acceptance of an application transaction (`ApplicationSignerAccepts`):

* **what is accepted now and was not** pays a refund at a whole address with a stake part
  (`return_accepted_only_now_pays_a_whole_address`);
* **what was accepted and is not now** is one case (`return_no_longer_accepted_is_paid_at_the_payers_stake_part`):
  the refund is owed to the payer's payment credential alone and is paid, in whole or in part, to the
  payer's own address with its stake part. The application's validator refuses it; the model counted it,
  because it compared the payment credential alone.

Both that one case and `plain_returns_are_judged_as_before` ask that every request the transaction folds
was booked (`Application.FoldedRequestsBooked`), as every folded request of a ledger history was
(`Application.folded_requests_were_booked`). A request nobody could book commits any datum, a repayment
datum included, and the old sum counted the holding delivered for it as a refund at its payment
credential (`WholeAddressControls.never_booked_request_no_longer_accepted`). The new sum refuses that too.

A number stands for a payment credential or for an address with a stake part, never for both
(`Interpretation.addressOf_credential`). The comparisons are about transactions whose outputs, and
whose payer, are written with payment credentials (`WrittenWithCredentials`), as every transaction of
the ledger is.

For a checkpoint step the comparison is of the signer's payment statement
(`CheckpointNothingButPayments`). What the checkpoint's validator counts (`Custody.paidToAddressNaming`)
is not compared here: its index, amount and exactness belong to issue 778. -/

namespace CardanoKeri.Signer
open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Checkpoint (Flow)

/-! ## The model as it was -/

/-- What the application counted for a refund before: at the payment credential, whatever the stake
part. -/
def paidToNamingBefore (i : Interpretation) (outputs : List ObservedOutput) (address : Nat)
    (ref : OutRef) : Nat :=
  ((outputs.filter fun x => x.credential == address && i.repays x == some ref).map (·.lovelace)).sum

/-- `Application.moneyRouted` as it was. -/
def moneyRoutedBefore (i : Interpretation) (release : PublishedRelease) (o : Observation) : Bool :=
  let returns := requiredReturns i release o
  returns.all (fun entry =>
    ((returns.filter fun other => other.1 == entry.1).map (·.2.2)).sum ≤
      paidToNamingBefore i o.outputs entry.2.1 entry.1) &&
  requiredTreasury i release o ≤ o.donation

/-- `Application.accepted` as it was. -/
def acceptedBefore (i : Interpretation) (env : Application.Env) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) : Bool :=
  recordsUnspent i release o && inputsCovered release o &&
    o.actions.all (action i env rp cp release o) && moneyRoutedBefore i release o &&
    mintClosed i release o && bookedOnce o

/-- A payment as the signer read it before: at an address with no stake part. -/
def paymentNamingBefore (i : Interpretation) (ref : OutRef) (x : ObservedOutput) : Bool :=
  x.assets == [] && x.stakingCredential == none && i.repays x == some ref

def isRefundBefore (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (x : ObservedOutput) : Bool :=
  (requiredReturns i release o).any fun entry =>
    entry.2.1 == x.credential && paymentNamingBefore i entry.1 x

def paidNamingBefore (i : Interpretation) (outputs : List ObservedOutput) (address : Nat)
    (ref : OutRef) : Nat :=
  ((outputs.filter fun x => x.credential == address && paymentNamingBefore i ref x).map
    (·.lovelace)).sum

/-- `NothingButPayments` as it was. -/
def NothingButPaymentsBefore (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) : Prop :=
  (∀ index x, o.outputs[index]? = some x →
    returnsTo payer x = true ∨ o.actions.any (places i release genesis o index x) = true ∨
      isRefundBefore i release o x = true) ∧
  (∀ entry ∈ requiredReturns i release o, entry.2.1 ≠ payer.paymentCredential →
    paidNamingBefore i o.outputs entry.2.1 entry.1 =
      owedNaming (requiredReturns i release o) entry.1) ∧
  DonationIs (requiredTreasury i release o) o

/-- The Bool form of `NothingButPaymentsBefore`, for evaluation. -/
def nothingButPaymentsBeforeB (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) : Bool :=
  (o.outputs.zipIdx.all fun (x, index) =>
    returnsTo payer x || o.actions.any (places i release genesis o index x) ||
      isRefundBefore i release o x) &&
  ((requiredReturns i release o).all fun entry =>
    entry.2.1 == payer.paymentCredential ||
      paidNamingBefore i o.outputs entry.2.1 entry.1 ==
        owedNaming (requiredReturns i release o) entry.1) &&
  donationIsB (requiredTreasury i release o) o

/-- The Bool form of `NothingButPaymentsBefore` agrees with it. -/
theorem nothingButPaymentsBeforeB_iff (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) :
    nothingButPaymentsBeforeB i release genesis payer o = true ↔
      NothingButPaymentsBefore i release genesis payer o := by
  unfold nothingButPaymentsBeforeB NothingButPaymentsBefore
  rw [Bool.and_eq_true, Bool.and_eq_true, and_assoc]
  refine and_congr ?_ (and_congr ?_ (donationIsB_iff _ o))
  · rw [zipIdx_all_iff o.outputs (fun x index => returnsTo payer x ||
      o.actions.any (places i release genesis o index x) || isRefundBefore i release o x)]
    simp only [Bool.or_eq_true, or_assoc]
  · simp only [List.all_eq_true, Bool.or_eq_true, beq_iff_eq]
    exact forall_congr' fun entry => forall_congr' fun _ => Decidable.or_iff_not_imp_left

/-- `ApplicationSignerAccepts` as it was. -/
def ApplicationSignerAcceptsBefore (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) : Prop :=
  acceptedBefore i env rp cp release o = true ∧
    NothingButPaymentsBefore i release genesis payer o ∧ OnlyDeploymentScripts d script o

/-- A checkpoint's payment as the signer read it before. -/
def paymentOfBefore (i : Interpretation) (ref : OutRef) (x : ObservedOutput) : Option (Nat × Nat) :=
  if paymentNamingBefore i ref x then (i.refundTo x.credential).map fun address =>
    (address, x.lovelace) else none

def unaccountedByBefore (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation) :
    List (Option (Nat × Nat)) :=
  payments.foldl (fun rest q => rest.erase (some q))
    ((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map (paymentOfBefore i ref))

/-- The outputs and the payer are written with payment credentials: none of their credentials is a
number that stands for an address with a stake part. -/
def WrittenWithCredentials (i : Interpretation) (payer : Address) (o : Observation) : Prop :=
  i.addressOf payer.paymentCredential = ⟨payer.paymentCredential, none⟩ ∧
    ∀ x ∈ o.outputs, i.addressOf x.credential = ⟨x.credential, none⟩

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

/-- **Every address but the payer's own gets exactly what it is owed.** Given a transaction the signer
accepts and a refund owed to an address that is neither the payer's whole address nor the payer's
payment credential with no stake part: the payer's payment credential with a stranger's stake part is
such an address. Then the tagged outputs at that whole address hold exactly what the returns of the
request owe. -/
theorem refund_is_exactly_what_is_owed (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation)
    (accepts : ApplicationSignerAccepts i env rp cp release genesis d script payer o)
    (entry : OutRef × Nat × Nat) (owes : entry ∈ requiredReturns i release o)
    (notPayer : i.addressOf entry.2.1 ≠ payer)
    (notPayersKey : i.addressOf entry.2.1 ≠ ⟨payer.paymentCredential, none⟩) :
    ((o.outputs.filter fun x => x.address == i.addressOf entry.2.1 && x.assets == [] &&
        i.repays x == some entry.1).map (·.lovelace)).sum =
      (((requiredReturns i release o).filter fun other => other.1 == entry.1).map (·.2.2)).sum := by
  sorry

/-- **What the signer accepts now and did not accept before pays a refund at a whole address with a
stake part.** The payment names the request, is at the address the request names, and is exactly what
is owed when that address is not the payer's. -/
theorem return_accepted_only_now_pays_a_whole_address (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (written : WrittenWithCredentials i payer o)
    (now : ApplicationSignerAccepts i env rp cp release genesis d script payer o)
    (notBefore : ¬ ApplicationSignerAcceptsBefore i env rp cp release genesis d script payer o) :
    ∃ entry ∈ requiredReturns i release o,
      (i.addressOf entry.2.1).stakingCredential ≠ none ∧
      (∃ x ∈ o.outputs, x.address = i.addressOf entry.2.1 ∧ i.repays x = some entry.1) ∧
      (owedToPayer i payer entry.2.1 = false →
        paidNaming i o.outputs entry.2.1 entry.1 =
          owedNaming (requiredReturns i release o) entry.1) := by
  sorry

/-- **One acceptance disappears, and no other.** Given a transaction whose folded requests were booked.
What the signer accepted before and does not accept now owes a refund to the payer's payment credential
alone, the payer's address has a stake part, an output that names the request is at that address of the
payer, and the outputs at the payment credential alone hold less than what is owed. -/
theorem return_no_longer_accepted_is_paid_at_the_payers_stake_part (i : Interpretation)
    (env : Application.Env) (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (written : WrittenWithCredentials i payer o)
    (booked : FoldedRequestsBooked i o)
    (before : ApplicationSignerAcceptsBefore i env rp cp release genesis d script payer o)
    (notNow : ¬ ApplicationSignerAccepts i env rp cp release genesis d script payer o) :
    ∃ entry ∈ requiredReturns i release o,
      i.addressOf entry.2.1 = ⟨payer.paymentCredential, none⟩ ∧ payer.stakingCredential ≠ none ∧
      (∃ x ∈ o.outputs, x.address = payer ∧ i.repays x = some entry.1) ∧
      paidToNaming i o.outputs entry.2.1 entry.1 <
        owedNaming (requiredReturns i release o) entry.1 := by
  sorry

/-- **For a payer with no stake part, returns owed to addresses with no stake part are judged as
before**, by the signer's whole acceptance, when the folded requests were booked. -/
theorem plain_returns_are_judged_as_before (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (genesis : GenesisAmounts) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (o : Observation) (written : WrittenWithCredentials i payer o)
    (booked : FoldedRequestsBooked i o) (plainPayer : payer.stakingCredential = none)
    (plain : ∀ entry ∈ requiredReturns i release o,
      (i.addressOf entry.2.1).stakingCredential = none) :
    ApplicationSignerAccepts i env rp cp release genesis d script payer o ↔
      ApplicationSignerAcceptsBefore i env rp cp release genesis d script payer o := by
  sorry

/-- **A refund at the same payment credential with another stake part, or with none, is refused.**
Given an output that is not the payer's and that no action places, naming a returned request. When its
payment credential is the one a return of that request owes, and its stake part is the owed one of no
return of that request. Then the transaction is not nothing but the step's payments. -/
theorem refund_with_another_stake_part_refused (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) (index : Nat) (x : ObservedOutput)
    (at_ : o.outputs[index]? = some x) (notPayer : returnsTo payer x = false)
    (notPlaced : o.actions.any (places i release genesis o index x) = false)
    (entry : OutRef × Nat × Nat) (_owes : entry ∈ requiredReturns i release o)
    (_names : i.repays x = some entry.1)
    (_sameKey : x.credential = (i.addressOf entry.2.1).paymentCredential)
    (otherStake : ∀ other ∈ requiredReturns i release o, i.repays x = some other.1 →
      x.stakingCredential ≠ (i.addressOf other.2.1).stakingCredential) :
    ¬ NothingButPayments i release genesis payer o := by
  sorry

/-! ## A checkpoint step -/

/-- **What the signer reads as a checkpoint's payment, in both directions.** An output reads as the
payment of `amount` to the recorded address `owed` exactly when it is at the one whole address with
those ledger bytes, holds that amount and no token, and names the checkpoint. -/
theorem checkpoint_payment_is_at_the_whole_address (i : Interpretation) (ref : OutRef)
    (x : ObservedOutput) (owed amount : Nat) :
    paymentOf i ref x = some (owed, amount) ↔
      (∃ payee, i.ledgerBytes payee = some owed ∧ x.credential = payee.paymentCredential ∧
        x.stakingCredential = payee.stakingCredential) ∧
      x.lovelace = amount ∧ x.assets = [] ∧ i.repays x = some ref := by
  sorry

/-- **Each payment a flow owes accounts for one output, and every other output is refused.** The
outputs beyond the payer and the successor are accounted for exactly when each reading occurs among
them at most as often as the payments owe it: a payment made twice, with another amount, to another
address or owed by nothing is left over. -/
theorem accounted_iff_each_payment_is_owed (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation) :
    unaccountedBy i ref payer isSuccessor payments o = [] ↔
      ∀ read : Option (Nat × Nat),
        ((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map
          (paymentOf i ref)).count read ≤ (payments.map some).count read := by
  sorry

/-- **No checkpoint step the signer's payment statement passed is refused by it now.** -/
theorem checkpoint_accounts_are_kept (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation)
    (written : WrittenWithCredentials i payer o)
    (before : unaccountedByBefore i ref payer isSuccessor payments o = []) :
    unaccountedBy i ref payer isSuccessor payments o = [] := by
  sorry

/-- **A checkpoint step passes now and did not before only for a payment at a whole address with a
stake part**, which the step owes: the address and the amount are those of one of its payments. -/
theorem checkpoint_accounted_only_now_pays_a_whole_address (i : Interpretation) (ref : OutRef)
    (payer : Address) (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat))
    (o : Observation) (written : WrittenWithCredentials i payer o)
    (now : unaccountedBy i ref payer isSuccessor payments o = [])
    (notBefore : unaccountedByBefore i ref payer isSuccessor payments o ≠ []) :
    ∃ x ∈ o.outputs, returnsTo payer x = false ∧ isSuccessor x = false ∧
      x.stakingCredential ≠ none ∧ x.assets = [] ∧ i.repays x = some ref ∧
      ∃ owed ∈ payments, i.ledgerBytes x.address = some owed.1 ∧ x.lovelace = owed.2 := by
  sorry

end CardanoKeri.Signer
