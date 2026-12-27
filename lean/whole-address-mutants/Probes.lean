import CardanoKeri.Signer.WholeAddressControls

/-! The named observations of the whole-address mutants: the signer's whole acceptance of a return
(`judged`, before and now), and what a checkpoint payment is read as. Every expected value is written by
hand; the transactions are those of `Signer/WholeAddressControls.lean`. -/
namespace CardanoKeri.Signer.WholeAddressControls
open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Signer CardanoKeri.Signer.Run
open CardanoKeri.ConsumerIdentity.Bytes (pack)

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
