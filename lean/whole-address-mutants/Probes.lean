import CardanoKeri.Signer.WholeAddressControls

/-! The named observations of the whole-address mutants: the signer's whole acceptance of a return
(`judged`, before and now), and what a checkpoint payment is read as. Every expected value is written by
hand; the transactions are those of `Signer/WholeAddressControls.lean`. -/
namespace CardanoKeri.Signer.WholeAddressControls
open Singular SingularApplicationHeld CardanoKeri.Application
open CardanoKeri.Signer CardanoKeri.Signer.Run

def accepts (reading : Interpretation) (payer : Address) (outputs : List ObservedOutput) : Bool :=
  (judged reading payer outputs).2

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
  ("checkpointStaked", leftOver [checkpointRefundAt 0 (some 77) 6] == []),
  ("checkpointKeyAlone", leftOver [checkpointRefundAt 0 none 6] == [some (42, 6)]),
  ("checkpointOtherStake", leftOver [checkpointRefundAt 0 (some 78) 6] == [some (4278, 6)])]

#eval probes.forM fun (name, value) => IO.println s!"PROBE {name} {value}"

end CardanoKeri.Signer.WholeAddressControls
