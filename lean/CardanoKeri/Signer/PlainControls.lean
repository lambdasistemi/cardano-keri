import CardanoKeri.Signer.Controls

/-! # Controls for the fields of a bare payment

`plain` (`Statements.lean`) says a payment is bare: no token, no datum and no stake credential.
The token test has its control (`paymentWithToken`); the datum test and the stake credential test
each get one, on the same rotation: the hunter's payment, which the flow owes, is made with a
datum, or with a stake credential. The payment is then not the one the flow owes, so the spend is
not nothing but its payments. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint
open CardanoKeri.Application.Custody CardanoKeri.Signer.Run CardanoKeri.Signer.Shapes
open CardanoKeri.Checkpoint.Examples

/-- The hunter's payment carrying a datum. -/
def paymentWithDatum : Observation :=
  {rotationOfFive with outputs := [advanced, {cash 103 1 6 1 with datum := .application 801},
    {cash 103 2 5 10 with assets := [(advanceAsset, 1)]}]}

/-- The hunter's payment at an address with a stake credential. -/
def paymentWithStake : Observation :=
  {rotationOfFive with outputs := [advanced, {cash 103 1 6 1 with stakingCredential := some 77},
    {cash 103 2 5 10 with assets := [(advanceAsset, 1)]}]}

/-- A payment the flow owes carries no datum. -/
theorem checkpoint_payment_carries_no_datum :
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
        (payerOf 5) carrier rotatedFlow (.present rotatedLive) paymentWithDatum := by
  signer_decide

/-- A payment the flow owes carries no stake credential. -/
theorem checkpoint_payment_carries_no_stake_credential :
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
        (payerOf 5) carrier rotatedFlow (.present rotatedLive) paymentWithStake := by
  signer_decide

end CardanoKeri.Signer
