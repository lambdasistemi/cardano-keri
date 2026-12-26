import CardanoKeri.Signer.WholeAddress

/-! # A return to a refund address with a stake part, evaluated

The run's return (`returnObs`: the request, 802, owes its refund address 16), with a request whose
refund address is payment credential 42 with stake part 77 (written 4277 in the fixture's reading of
an address). The honest return pays that whole address. Its three neighbours pay the payment
credential alone, the same credential with another stake part, and one lovelace less; the application
and the signer refuse each. -/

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

/-- The return whose refund output has a stake part and holds an amount. -/
def returnPaying (stake : Option Nat) (amount : Nat) : Observation :=
  { returnObs with outputs :=
    [{ cash 104 0 42 amount with datum := .application 802, stakingCredential := stake }, cash 104 1 6 11] }

/-- **The honest return is accepted**, by the application and by the signer; before, the signer
refused it. -/
theorem honest_return_to_a_stake_part_accepted :
    accepted staked aenv rp cp release (returnPaying (some 77) 16) = true ∧
    NothingButPayments staked release runGenesis (payerOf 6) (returnPaying (some 77) 16) ∧
    isRefundBefore staked release (returnPaying (some 77) 16)
      { cash 104 0 42 16 with datum := .application 802, stakingCredential := some 77 } = false := by
  signer_decide

/-- **The same payment credential alone, or with another stake part, is refused** by the application
and by the signer; so is a refund short by one. -/
theorem return_beside_the_whole_address_refused :
    accepted staked aenv rp cp release (returnPaying none 16) = false ∧
    accepted staked aenv rp cp release (returnPaying (some 78) 16) = false ∧
    accepted staked aenv rp cp release (returnPaying (some 77) 15) = false ∧
    ¬ NothingButPayments staked release runGenesis (payerOf 6) (returnPaying none 16) ∧
    ¬ NothingButPayments staked release runGenesis (payerOf 6) (returnPaying (some 78) 16) ∧
    ¬ NothingButPayments staked release runGenesis (payerOf 6) (returnPaying (some 77) 15) := by
  signer_decide

/-- A checkpoint's refund at the recorded whole address reads as that payment; at the payment
credential alone it reads as a payment to another address, and with another stake part as none. -/
theorem checkpoint_refund_reads_at_the_whole_address :
    paymentOf i ⟨103, 0⟩ { cash 1 0 42 6 with datum := .application 801, stakingCredential := some 77 } =
      some (4277, 6) ∧
    paymentOf i ⟨103, 0⟩ { cash 1 0 42 6 with datum := .application 801 } = some (42, 6) ∧
    paymentOf i ⟨103, 0⟩ { cash 1 0 42 6 with datum := .application 801, stakingCredential := some 78 } =
      none := by
  signer_decide

end CardanoKeri.Signer.WholeAddressControls
