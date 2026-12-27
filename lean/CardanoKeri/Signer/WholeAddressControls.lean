import CardanoKeri.Signer.WholeAddress

/-! # Returns and checkpoint payments at whole addresses, evaluated

The run's return: the request, 802, owes its refund address 16. The payment credential is 42; with stake
part 77 the address is written 4277, with stake part 78 it is written 4278. `judged` is the signer's whole
acceptance of the return, before and now. Every expected value is written here by hand.

| owed to | the payer | paid | before | now |
|---|---|---|---|---|
| 42 with 77 | 6 | 16 there | refused | accepted |
| 42 with 77 | 6 | 7 and 9 there | refused | accepted |
| 42 with 77 | 6 | 16 at 42 alone, or at 42 with 78 | refused | refused |
| 42 with 77 | 6 | 15 or 17 there | refused | refused |
| 42 with 77 | 42 with 77 | 17 there | refused | accepted: the payer's own |
| 42 with 77 | 42 with 78, or 42 alone | 17 there | refused | refused: a stranger's stake part |
| 42 alone | 42 with 77 | 17 there | accepted | accepted: the payer's key |
| 42 alone | 42 with 77 | 16 at 42 with 77 | accepted | refused: the one that disappears |
| 42 alone | 6 | 16 there; 17 there | accepted; refused | accepted; refused | -/

set_option autoImplicit false

namespace CardanoKeri.Signer.WholeAddressControls
open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint
open CardanoKeri.Application.Custody CardanoKeri.Signer CardanoKeri.Signer.Run

/-- The run's request, with the refund address 42 with stake part 77. -/
def stakedData : RegistrationData := { data with refundAddress := 4277 }

theorem reads_as_the_run (raw : Nat)
    (h : (if raw == 700 then some (ApplicationDatum.registration stakedData) else none) ≠ none) :
    i.decode raw ≠ none := by
  by_cases h700 : raw == 700
  · have : raw = 700 := by simpa using h700
    subst this
    decide
  · simp [h700] at h

/-- The run's interpretation, reading that request. -/
def staked : Interpretation :=
  { i with
    decode := fun raw => if raw == 700 then some (.registration stakedData) else none
    decodersDisjoint := fun raw h => i.decodersDisjoint raw (reads_as_the_run raw h)
    repaymentDisjoint := by
      intro raw h
      obtain ⟨request, rest⟩ := i.repaymentDisjoint raw h
      refine ⟨?_, rest⟩
      exact Decidable.byContradiction fun c => reads_as_the_run raw c request
    requestNotCheckpoint := fun raw h => i.requestNotCheckpoint raw (reads_as_the_run raw h)
    requestNotRecorded := fun raw h => i.requestNotRecorded raw (reads_as_the_run raw h) }

/-- The run's return with the payer's change at `payer`, paying the outputs given. -/
def returnPaying (payer : Address) (outputs : List ObservedOutput) : Observation :=
  { returnObs with
    inputs := [request, { returnFunds with
      credential := payer.paymentCredential, stakingCredential := payer.stakingCredential }]
    outputs := outputs ++ [{ cash 104 9 payer.paymentCredential 11 with
      stakingCredential := payer.stakingCredential }] }

/-- An output that names the request 802: at payment credential 42, with a stake part or none. -/
def refundAt (index : Nat) (stake : Option Nat) (amount : Nat) : ObservedOutput :=
  { cash 104 index 42 amount with datum := .application 802, stakingCredential := stake }

/-- The signer's whole acceptance of a return: before, and now. -/
def judged (reading : Interpretation) (payer : Address) (outputs : List ObservedOutput) : Bool × Bool :=
  let o := returnPaying payer outputs
  (acceptedBefore reading aenv rp cp release o &&
      nothingButPaymentsBeforeB reading release runGenesis payer o &&
      onlyDeploymentScriptsB runScripts runScript o,
    applicationSignerAcceptsB reading aenv rp cp release runGenesis runScripts runScript payer o)

/-- **An honest return to an address with a stake part is accepted now**, in one payment or in two. -/
theorem honest_return_to_a_stake_part_accepted :
    judged staked (payerOf 6) [refundAt 0 (some 77) 16] = (false, true) ∧
    judged staked (payerOf 6) [refundAt 0 (some 77) 7, refundAt 1 (some 77) 9] = (false, true) := by
  signer_decide

/-- **Beside the whole address, or with another amount, it is refused.** -/
theorem return_beside_the_whole_address_refused :
    judged staked (payerOf 6) [refundAt 0 none 16] = (false, false) ∧
    judged staked (payerOf 6) [refundAt 0 (some 78) 16] = (false, false) ∧
    judged staked (payerOf 6) [refundAt 0 (some 77) 15] = (false, false) ∧
    judged staked (payerOf 6) [refundAt 0 (some 77) 17] = (false, false) := by
  signer_decide

/-- **The amount is free only at the payer's own address.** At the payer's whole address it is; at the
payer's payment credential with a stranger's stake part, 17 for 16 is refused and 16 accepted, whether
the payer's own address has another stake part or none. -/
theorem strangers_stake_part_gets_exactly_what_is_owed :
    judged staked ⟨42, some 77⟩ [refundAt 0 (some 77) 17] = (false, true) ∧
    judged staked ⟨42, some 78⟩ [refundAt 0 (some 77) 17] = (false, false) ∧
    judged staked ⟨42, some 78⟩ [refundAt 0 (some 77) 16] = (false, true) ∧
    judged staked (payerOf 42) [refundAt 0 (some 77) 17] = (false, false) ∧
    judged staked (payerOf 42) [refundAt 0 (some 77) 16] = (false, true) := by
  signer_decide

/-- **Owed to the payer's payment credential alone, the amount stays free, as before.** -/
theorem payers_key_alone_stays_free :
    judged i ⟨42, some 77⟩ [refundAt 0 none 17] = (true, true) ∧
    judged i ⟨42, some 77⟩ [refundAt 0 none 16] = (true, true) := by
  signer_decide

/-- **The one acceptance that disappears**: owed to the payer's payment credential alone, paid to the
payer's own address with its stake part. The application refuses it. -/
theorem paid_at_the_payers_stake_part_no_longer_accepted :
    judged i ⟨42, some 77⟩ [refundAt 0 (some 77) 16] = (true, false) ∧
    accepted i aenv rp cp release (returnPaying ⟨42, some 77⟩ [refundAt 0 (some 77) 16]) = false := by
  signer_decide

/-- **Owed to somebody else's payment credential alone, nothing changes.** -/
theorem plain_return_to_another_as_before :
    judged i (payerOf 6) [refundAt 0 none 16] = (true, true) ∧
    judged i (payerOf 6) [refundAt 0 none 17] = (false, false) ∧
    judged i (payerOf 6) [refundAt 0 (some 77) 16] = (false, false) := by
  signer_decide

/-- **The sums, by hand.** A payment of 16 at 42 with 77, beside 5 at 42 alone and 3 at 42 with 78, all
naming the request: the address with 77 is paid 16, the credential alone 5. -/
theorem sums_count_the_whole_address :
    let outputs := [refundAt 0 (some 77) 16, refundAt 1 none 5, refundAt 2 (some 78) 3]
    paidToNaming i outputs 4277 request.reference = 16 ∧
    paidToNaming i outputs 42 request.reference = 5 ∧
    paidNaming i outputs 4277 request.reference = 16 ∧
    paidNaming i outputs 42 request.reference = 5 ∧
    paidToAddressNaming i outputs 4277 request.reference = 16 ∧
    paidToAddressNaming i outputs 42 request.reference = 5 := by
  signer_decide

/-- **No reading takes one number for a payment credential and for an address with a stake part.** The
reading under which 17 was accepted for a debt of 16 does not exist. -/
theorem no_number_stands_for_both (reading : Interpretation) (credential stake : Nat) :
    reading.addressOf credential ≠ ⟨credential, some stake⟩ := by
  intro both
  have alone := reading.addressOf_credential credential
  rw [both] at alone
  simp [both] at alone

/-! ## A checkpoint step -/

/-- An output that names the checkpoint 103#0: at payment credential 42, with a stake part or none. -/
def checkpointRefundAt (index : Nat) (stake : Option Nat) (amount : Nat) : ObservedOutput :=
  { cash 1 index 42 amount with datum := .application 801, stakingCredential := stake }

/-- **An output reads as a payment to the address it is at**, with each stake part and with none. -/
theorem checkpoint_refund_reads_at_the_whole_address :
    paymentOf i ⟨103, 0⟩ (checkpointRefundAt 0 (some 77) 6) = some (4277, 6) ∧
    paymentOf i ⟨103, 0⟩ (checkpointRefundAt 0 (some 78) 6) = some (4278, 6) ∧
    paymentOf i ⟨103, 0⟩ (checkpointRefundAt 0 none 6) = some (42, 6) ∧
    paymentOf i ⟨103, 0⟩ (checkpointRefundAt 0 (some 79) 6) = none := by
  signer_decide

/-- What is left over of the outputs given, when the step owes 6 to 42 with 77. -/
def leftOver (outputs : List ObservedOutput) : List (Option (Nat × Nat)) :=
  unaccountedBy i ⟨103, 0⟩ (payerOf 6) (fun _ => false) [(4277, 6)] { returnObs with outputs := outputs }

/-- **One payment of the step accounts for one output**: made twice, with another amount, at another
stake part or at the payment credential alone, it is left over. -/
theorem one_payment_accounts_for_one_output :
    leftOver [checkpointRefundAt 0 (some 77) 6] = [] ∧
    leftOver [checkpointRefundAt 0 (some 77) 6, checkpointRefundAt 1 (some 77) 6] = [some (4277, 6)] ∧
    leftOver [checkpointRefundAt 0 (some 77) 7] = [some (4277, 7)] ∧
    leftOver [checkpointRefundAt 0 (some 78) 6] = [some (4278, 6)] ∧
    leftOver [checkpointRefundAt 0 none 6] = [some (42, 6)] := by
  signer_decide

end CardanoKeri.Signer.WholeAddressControls
