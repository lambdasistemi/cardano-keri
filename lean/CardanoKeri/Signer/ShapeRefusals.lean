import CardanoKeri.Signer.Refusals

/-! # The signer refuses the altered commitment and attestation transactions

For the steps with a declared shape (`Signer/Shapes.lean`), each row states: the signer accepts
the honest transaction of `Signer/ShapeRun.lean`; the step's own transcribed validator check
accepts the altered transaction (so the alteration is invisible to the validator, as on the
devnet); and the signer refuses the altered transaction. The alterations are those of the
necessity study, and for the attestation burn also the two the study found the freshness machine
accepting: the other attestation burnt instead of the chosen one
(`Burn.another_may_be_burnt_instead`), and both burnt in one transaction
(`Burn.both_may_be_burnt`). -/

set_option autoImplicit false

namespace CardanoKeri.Signer.Shapes

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Signer
open CardanoKeri.Signer.Run

/-- The honest transaction is accepted by the signer; the altered one by the step's own check
alone, and refused by the signer. -/
def ShapeRefused (accepts : Acceptor) (stepAccepts : Observation → Prop)
    (clause : Acceptor → Observation → Prop) (payer : Address) (honest altered : Observation) :
    Prop :=
  accepts payer scripts isScript honest ∧ stepAccepts altered ∧ clause accepts altered

def p42 : Address := payerOf 42
def p9 : Address := payerOf 9

abbrev openAccepts : Acceptor := fun payer d script o =>
  CommitmentOpenSignerAccepts commitmentTerms d script payer openSeed o
abbrev revealAccepts : Acceptor := fun payer d script o =>
  CommitmentRevealSignerAccepts commitmentTerms d script payer commitmentInput.reference 0 o
abbrev sweepAccepts : Acceptor := fun payer d script o =>
  CommitmentSweepSignerAccepts commitmentTerms d script payer commitmentInput.reference 0 o
abbrev mintAccepts : Acceptor := fun payer d script o =>
  AttestationMintSignerAccepts attestationTerms d script payer o
abbrev burnAccepts : Acceptor := fun payer d script o =>
  AttestationBurnSignerAccepts attestationTerms d script payer 700 o

/-! ## Opening a commitment -/

theorem opening_diverted_refused :
    ShapeRefused openAccepts (fun o => commitmentOpenAccepts commitmentTerms openSeed o = true)
      PaymentsRefused p42 openingObs (diverted.apply openingObs) := by sorry
theorem opening_foreignMint_refused :
    ShapeRefused openAccepts (fun o => commitmentOpenAccepts commitmentTerms openSeed o = true)
      ScriptsRefused p42 openingObs (foreignMint.apply openingObs) := by sorry
theorem opening_foreignSpend_refused :
    ShapeRefused openAccepts (fun o => commitmentOpenAccepts commitmentTerms openSeed o = true)
      ScriptsRefused p42 openingObs (foreignSpend.apply openingObs) := by sorry
theorem opening_foreignRun_refused :
    ShapeRefused openAccepts (fun o => commitmentOpenAccepts commitmentTerms openSeed o = true)
      ScriptsRefused p42 openingObs (foreignRun.apply openingObs) := by sorry

/-! ## Revealing a commitment -/

theorem reveal_diverted_refused :
    ShapeRefused revealAccepts
      (fun o => commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 o = true)
      PaymentsRefused p9 revealObs (diverted.apply revealObs) := by sorry
theorem reveal_foreignMint_refused :
    ShapeRefused revealAccepts
      (fun o => commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 o = true)
      ScriptsRefused p9 revealObs (foreignMint.apply revealObs) := by sorry
theorem reveal_foreignSpend_refused :
    ShapeRefused revealAccepts
      (fun o => commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 o = true)
      ScriptsRefused p9 revealObs (foreignSpend.apply revealObs) := by sorry
theorem reveal_foreignRun_refused :
    ShapeRefused revealAccepts
      (fun o => commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 o = true)
      ScriptsRefused p9 revealObs (foreignRun.apply revealObs) := by sorry

/-! ## Sweeping an expired commitment -/

theorem sweep_diverted_refused :
    ShapeRefused sweepAccepts
      (fun o => commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 o = true)
      PaymentsRefused p9 sweepObs (diverted.apply sweepObs) := by sorry
theorem sweep_foreignMint_refused :
    ShapeRefused sweepAccepts
      (fun o => commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 o = true)
      ScriptsRefused p9 sweepObs (foreignMint.apply sweepObs) := by sorry
theorem sweep_foreignSpend_refused :
    ShapeRefused sweepAccepts
      (fun o => commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 o = true)
      ScriptsRefused p9 sweepObs (foreignSpend.apply sweepObs) := by sorry
theorem sweep_foreignRun_refused :
    ShapeRefused sweepAccepts
      (fun o => commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 o = true)
      ScriptsRefused p9 sweepObs (foreignRun.apply sweepObs) := by sorry

/-! ## Minting an attestation -/

theorem attestationMint_diverted_refused :
    ShapeRefused mintAccepts (fun o => attestationMintAccepts attestationTerms o = true)
      PaymentsRefused p42 mintObs (diverted.apply mintObs) := by sorry
theorem attestationMint_foreignMint_refused :
    ShapeRefused mintAccepts (fun o => attestationMintAccepts attestationTerms o = true)
      ScriptsRefused p42 mintObs (foreignMint.apply mintObs) := by sorry
theorem attestationMint_foreignSpend_refused :
    ShapeRefused mintAccepts (fun o => attestationMintAccepts attestationTerms o = true)
      ScriptsRefused p42 mintObs (foreignSpend.apply mintObs) := by sorry
theorem attestationMint_foreignRun_refused :
    ShapeRefused mintAccepts (fun o => attestationMintAccepts attestationTerms o = true)
      ScriptsRefused p42 mintObs (foreignRun.apply mintObs) := by sorry

/-! ## Burning an attestation -/

theorem attestationBurn_diverted_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      PaymentsRefused p42 burnChosenObs (diverted.apply burnChosenObs) := by sorry
theorem attestationBurn_foreignMint_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      ScriptsRefused p42 burnChosenObs (foreignMint.apply burnChosenObs) := by sorry
theorem attestationBurn_foreignSpend_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      ScriptsRefused p42 burnChosenObs (foreignSpend.apply burnChosenObs) := by sorry
theorem attestationBurn_foreignRun_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      ScriptsRefused p42 burnChosenObs (foreignRun.apply burnChosenObs) := by sorry

/-- The other attestation burnt instead of the chosen one: the validator accepts it, the signer
refuses it (the model's `Burn.another_may_be_burnt_instead`). -/
theorem attestationBurn_another_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      (fun accepts o => ∀ d script, ¬ accepts p42 d script o) p42 burnChosenObs burnOtherObs := by
  sorry

/-- Both attestations burnt in one transaction: the validator accepts it, the signer refuses it
(the model's `Burn.both_may_be_burnt`, which shows the two burns one after the other). -/
theorem attestationBurn_both_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      (fun accepts o => ∀ d script, ¬ accepts p42 d script o) p42 burnChosenObs burnBothObs := by
  sorry

end CardanoKeri.Signer.Shapes
