import CardanoKeri.Signer.OutsideOutputs
import CardanoKeri.Signer.Controls

/-! # Outside the outputs: honest transactions, and one alteration for each part

The honest transactions are the run's own booking, a publication, and the run's conviction, whose
observation already shows the two observer scripts running (`Run.convictionObs`). Each alteration
changes one field, as a builder would who hands the payer a transaction to sign, and is refused.
The chain accepts each of the first three kinds: they were given to a local node on 24 December
2026, signed by the payer alone. -/

set_option autoImplicit false

namespace CardanoKeri.Signer.Outside

open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Signer CardanoKeri.Signer.Run

/-- The observers of the run's deployment: the scripts its conviction makes run. -/
def observers : Observers := ⟨52, 53⟩

/-- Which credentials of the run's reward accounts are scripts. -/
def observerScript (credential : Nat) : Bool := [52, 53].contains credential

def booking : SignedStep := .application (.bookRegistration 0)
def conviction : SignedStep := .checkpoint (.convict 7 Checkpoint.Examples.commitment)

/-- The booker's collateral, and the part of it that comes back. -/
def bookingBeside : BesideOutputs where
  collateralInputs := [bookerFunds]
  collateralReturn := some {bookerFunds with lovelace := bookerFunds.lovelace - 1}

def convictionBeside : BesideOutputs where
  withdrawals := [⟨52, 0⟩, ⟨53, 0⟩]
  collateralInputs := [cash 110 0 7 5]

/-- The builder of a hostile transaction: neither the payer nor a script. -/
def builder : Nat := 77

/-! ## Honest transactions -/

/-- **The run's booking passes the payment statement and the two statements together.** The payment
statement is one clause of the booking's acceptance in `Signer/Acceptance.lean`, not all of it. -/
theorem booking_passes_the_payment_statement_and_the_two :
    SignsWhole (NothingButPayments i release runGenesis (payerOf 42) regObs) observerScript
      observers booking regObs bookingBeside := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · exact (nothingButPaymentsB_iff ..).mp (by decide)
  · unfold SameTransaction; decide
  · decide
  · decide

/-- A publication carries nothing of this, and passes the two statements. -/
theorem publication_passes_the_two_statements :
    NothingBesideTheStep observers .publishScript {} ∧ CollateralReturnsToItsOwner {} := by decide

/-- The conviction needs its two empty withdrawals, and passes the two statements with them. -/
theorem conviction_passes_the_two_statements :
    SameTransaction observerScript convictionObs convictionBeside ∧
    NothingBesideTheStep observers conviction convictionBeside ∧
    CollateralReturnsToItsOwner convictionBeside := by
  refine ⟨?_, ?_, ?_⟩
  · unfold SameTransaction; decide
  · decide
  · decide

/-! ## One alteration for each part -/

/-- A registration certificate for the builder's key: the deposit is the payer's, and the builder
collects it. -/
theorem certificate_is_refused :
    ¬ NothingBesideTheStep observers booking {bookingBeside with certificates := [⟨builder, 2⟩]} := by
  decide

/-- A certificate that takes no deposit is refused as well: the rule names certificates, not
deposits. -/
theorem certificate_without_deposit_is_refused :
    ¬ NothingBesideTheStep observers booking {bookingBeside with certificates := [⟨builder, 0⟩]} := by
  decide

/-- A proposal whose deposit the chain pays back to the builder. -/
theorem proposal_is_refused :
    ¬ NothingBesideTheStep observers booking
      {bookingBeside with proposals := [⟨1, 1000, builder⟩]} := by decide

/-- A vote. -/
theorem vote_is_refused :
    ¬ NothingBesideTheStep observers booking {bookingBeside with votes := [builder]} := by decide

/-- A withdrawal, with lovelace or without: a booking needs none. -/
theorem withdrawal_is_refused :
    ¬ NothingBesideTheStep observers booking
      {bookingBeside with withdrawals := [⟨builder, 5⟩]} ∧
    ¬ NothingBesideTheStep observers booking {bookingBeside with withdrawals := [⟨52, 0⟩]} := by
  decide

/-- Each of the six application actions, asked for by name, refuses the conviction's two empty
withdrawals. -/
theorem no_application_action_needs_a_withdrawal :
    ∀ action ∈ ([.createConfiguration ⟨0, 0⟩ 0, .bookRegistration 0, .foldRegistration ⟨0, 0⟩ 0,
        .returnRegistration ⟨0, 0⟩, .foldTermination ⟨0, 0⟩ ⟨0, 0⟩ 0,
        .bookTermination ⟨0, 0⟩ 0 ⟨0, 0⟩ 0] : List Application.Action),
      ¬ NothingBesideTheStep observers (.application action) convictionBeside := by decide

/-- The conviction's allowance is its own two, and empty: an amount, a third account, and either
of the other parts are refused. -/
theorem conviction_allows_only_its_own_two :
    ¬ NothingBesideTheStep observers conviction
      {convictionBeside with withdrawals := [⟨52, 1⟩, ⟨53, 0⟩]} ∧
    ¬ NothingBesideTheStep observers conviction
      {convictionBeside with withdrawals := [⟨52, 0⟩, ⟨53, 0⟩, ⟨builder, 0⟩]} ∧
    ¬ NothingBesideTheStep observers conviction
      {convictionBeside with certificates := [⟨builder, 2⟩]} := by decide

/-- The collateral return goes to the builder. -/
theorem collateral_return_elsewhere_is_refused :
    ¬ CollateralReturnsToItsOwner
      {bookingBeside with collateralReturn := some (cash 102 0 builder 9)} := by decide

/-- The return goes to the owner's key at an address with somebody else's stake reference: the
whole address is compared. -/
theorem collateral_return_with_another_stake_reference_is_refused :
    ¬ CollateralReturnsToItsOwner
      {bookingBeside with
        collateralReturn := some {bookerFunds with stakingCredential := some builder}} := by decide

/-- Collateral of two owners: a return can be only one's, and is refused either way. -/
theorem collateral_of_two_owners_admits_no_return :
    ¬ CollateralReturnsToItsOwner
      {bookingBeside with collateralInputs := [bookerFunds, cash 102 1 builder 2]} ∧
    ¬ CollateralReturnsToItsOwner
      {bookingBeside with
        collateralInputs := [bookerFunds, cash 102 1 builder 2]
        collateralReturn := some (cash 102 0 builder 9)} := by decide

/-- A return with no collateral input: nobody paid, so it is refused at any address, the payer's
own included. -/
theorem collateral_return_that_nobody_paid_is_refused :
    ¬ CollateralReturnsToItsOwner {bookingBeside with collateralInputs := []} ∧
    ¬ CollateralReturnsToItsOwner
      {bookingBeside with
        collateralInputs := []
        collateralReturn := some (cash 102 0 builder 9)} := by decide

/-- A withdrawal at a script's account that the first observation does not show running belongs to another
transaction: the two observations are read of one. -/
theorem withdrawal_of_a_script_that_does_not_run_is_another_transaction :
    ¬ SameTransaction observerScript regObs convictionBeside := by
  unfold SameTransaction; decide

/-! ## What stays open -/

/-- **The whole collateral can be given up.** The two statements hold of the booking with no return
at all and with a return of one lovelace: a failed script then takes all of this payer's collateral,
or all of it but one. It goes to the chain's fees. -/
theorem the_whole_collateral_can_be_given_up :
    let noReturn := {bookingBeside with collateralReturn := none}
    let smallReturn := {bookingBeside with collateralReturn := some {bookerFunds with lovelace := 1}}
    NothingBesideTheStep observers booking noReturn ∧ CollateralReturnsToItsOwner noReturn ∧
    collateralGivenUp noReturn = bookerFunds.lovelace ∧
    NothingBesideTheStep observers booking smallReturn ∧ CollateralReturnsToItsOwner smallReturn ∧
    collateralGivenUp smallReturn = bookerFunds.lovelace - 1 := by decide

end CardanoKeri.Signer.Outside
