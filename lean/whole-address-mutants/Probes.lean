import CardanoKeri.Signer.BookingRefundControls
import CardanoKeri.Signer.CommitmentPayeeControls

/-! The named observations of the whole-address mutants: the signer's whole acceptance of a return
(`judged`, before and now), what a checkpoint payment is read as, and the signer's judgment of a booking
and of the opening of a commitment. Every expected value is written by hand; the transactions are those of
`Signer/WholeAddressControls.lean`, `Signer/BookingRefundControls.lean` and
`Signer/CommitmentPayeeControls.lean`. -/
namespace CardanoKeri.Signer.WholeAddressControls
open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Signer CardanoKeri.Signer.Run
open CardanoKeri.ConsumerIdentity.Bytes (pack)
open CardanoKeri.Application.Custody (paidToAddress paidToAddressNaming)
open CardanoKeri.Application.Vectors (ledgerBytes)

def accepts (reading : Interpretation) (payer : Address) (outputs : List ObservedOutput) : Bool :=
  (judged reading payer outputs).2

def three : List ObservedOutput :=
  [refundAt 0 (some 77) 16, refundAt 1 none 5, refundAt 2 (some 78) 3]

def probes : List (String × Bool) := [
  ("honestStaked", accepts staked (payerOf 6) [refundAt 0 (some 77) 16]),
  ("honestPlain", accepts i (payerOf 6) [refundAt 0 none 16]),
  ("chainRefusesKeyAlone",
    !accepted staked aenv rp cp release (returnPaying (payerOf 6) [refundAt 0 none 16])),
  ("chainRefusesOtherStake",
    !accepted staked aenv rp cp release (returnPaying (payerOf 6) [refundAt 0 (some 78) 16])),
  ("noStrayBesideTheRefund",
    !accepts staked (payerOf 6) [refundAt 0 (some 77) 16, refundAt 1 (some 78) 5]),
  ("strayIsNotCounted",
    paidNaming i [refundAt 0 (some 77) 16, refundAt 1 (some 78) 5] 4277 request.reference == 16),
  ("refusesMore", !accepts staked (payerOf 6) [refundAt 0 (some 77) 17]),
  ("strangersStakePart", !accepts staked ⟨42, some 78⟩ [refundAt 0 (some 77) 17]),
  ("payersKeyAlone", accepts i ⟨42, some 77⟩ [refundAt 0 none 17]),
  ("payersWholeAddress", accepts staked ⟨42, some 77⟩ [refundAt 0 (some 77) 17]),
  ("checkpointSumCountsTheWholeAddress",
    paidToAddressNaming i three 4277 request.reference == 16 &&
      paidToAddressNaming i three 42 request.reference == 5),
  ("totalCountsTheWholeAddress", paidTo i three 4277 == 16 && paidTo i three 42 == 5),
  ("composedTotalCountsTheWholeAddress",
    paidToAddress i three 4277 == 16 && paidToAddress i three 42 == 5),
  ("realStakePartRead",
    (readBytes (addressBytes true (someBytes (inlineBytes false)))).2.1 == some (pack (inlineBytes false))),
  ("realStakePartWritten",
    ledgerBytes ⟨pack (addressBytes false noStakeBytes), some (pack (inlineBytes true))⟩ ==
      some (pack (0x20 :: paymentHash ++ stakeHash))),
  ("checkpointStaked", leftOver [checkpointRefundAt 0 (some 77) 6] == []),
  ("checkpointKeyAlone", leftOver [checkpointRefundAt 0 none 6] == [some (42, 6)]),
  ("checkpointOtherStake", leftOver [checkpointRefundAt 0 (some 78) 6] == [some (4278, 6)])]

#eval probes.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Signer.WholeAddressControls

namespace CardanoKeri.Signer.BookingRefundControls
open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Signer CardanoKeri.Signer.Run

/-- The signer's judgment of a transaction, where the two requests refund `first` and `second`. -/
def signs (first second : Nat) (payer : Address) (o : Observation) : Bool :=
  applicationSignerAcceptsB (reading first second) aenv rp cp release runGenesis runScripts runScript payer o

def bookingProbes : List (String × Bool) := [
  ("bookingOwn", signs 42 0 (payerOf 42) (oneBooking (payerOf 42))),
  ("bookingOwnStaked", signs 4277 0 ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩)),
  ("bookingBenefactor", signs 6 0 (payerOf 6) (oneBooking (payerOf 6))),
  ("bookingSomebodyElse", !signs 42 0 (payerOf 6) (oneBooking (payerOf 6))),
  ("bookingStrangersStakePart", !signs 4278 0 ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩)),
  ("bookingPayersKeyAlone", !signs 42 0 ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩)),
  ("bookingOtherPaymentPart", !signs 677 0 ⟨42, some 77⟩ (oneBooking ⟨42, some 77⟩)),
  ("twoBookingsOwn",
    signs 42 42 (payerOf 42) (twoBookings (payerOf 42) [.bookRegistration 0, .bookRegistration 1])),
  ("secondBookingRead",
    !signs 42 6 (payerOf 42) (twoBookings (payerOf 42) [.bookRegistration 0, .bookRegistration 1])),
  ("firstBookingRead",
    !signs 6 42 (payerOf 42) (twoBookings (payerOf 42) [.bookRegistration 0, .bookRegistration 1])),
  ("thirdActionRead", !signs 42 6 (payerOf 42) (bookingAfterTwoActions (payerOf 42))),
  ("bookingPlainPayerStrangersStakePart", !signs 4278 0 (payerOf 42) (oneBooking (payerOf 42))),
  ("bookingAfterAFold",
    !signs 42 6 (payerOf 6) (foldAndBooking (payerOf 6) [.foldRegistration ⟨95, 3⟩ 1, .bookRegistration 0])),
  ("bookingBeforeAFold",
    !signs 42 6 (payerOf 6) (foldAndBooking (payerOf 6) [.bookRegistration 0, .foldRegistration ⟨95, 3⟩ 1])),
  ("returnNotRead", signs 42 0 (payerOf 6) returnObs),
  ("foldNotRead", signs 42 0 (payerOf 6) foldedObs)]

#eval bookingProbes.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Signer.BookingRefundControls

namespace CardanoKeri.Signer.CommitmentPayeeControls
open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Signer CardanoKeri.Signer.Run CardanoKeri.Signer.Shapes

/-- The signer's judgment of an opening whose commitment names `payee`. -/
def signs (payee : Nat) (payer : Address) (o : Observation) : Bool :=
  commitmentOpenSignerAcceptsB (naming payee) scripts isScript payer openSeed o

def openingProbes : List (String × Bool) := [
  ("openingOwn", signs 42 (payerOf 42) openingObs),
  ("openingOwnStaked", signs 42 staked stakedOpening),
  ("openingNamesAnother", !signs 9 (payerOf 42) openingObs),
  ("openingAfterTheChange", !signs 9 staked changeFirst),
  ("openingFromAnotherStakePart", !signs 9 staked paidFromAnotherStakePart),
  ("openingNamesTheStakePart", !signs 77 staked paidFromAnotherStakePart),
  ("openingSharedStakePartOnly", signs 9 staked (paidByOne 6 (some 77))),
  ("openingNamedKeyPaysNothing", signs 9 (payerOf 9) (paidByOne 42 none)),
  ("openingSignerPaysNothing", signs 9 (payerOf 6) (paidByOne 42 none)),
  ("openingSecondInputPays", !signs 6 (payerOf 42) (opening paidByTwo [])),
  ("openingFirstInputPays", !signs 6 (payerOf 42) (opening paidByTwo.reverse [])),
  ("openingOwnBesideAnother", signs 42 (payerOf 42) (opening paidByTwo []))]

#eval openingProbes.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Signer.CommitmentPayeeControls
