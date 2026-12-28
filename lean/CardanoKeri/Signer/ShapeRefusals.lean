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

/-- The opening of these rows is paid by 42 and names the payee 9, so the rows are about the acceptance
without what a commitment must name; the signer refuses that opening (`Signer/CommitmentPayeeControls.lean`). -/
abbrev openAccepts : Acceptor := fun payer d script o =>
  CommitmentOpenPaymentsAccepted commitmentTerms d script payer openSeed o
abbrev revealAccepts : Acceptor := fun payer d script o =>
  CommitmentRevealSignerAccepts commitmentTerms d script payer commitmentInput.reference 0 o
abbrev sweepAccepts : Acceptor := fun payer d script o =>
  CommitmentSweepSignerAccepts commitmentTerms d script payer commitmentInput.reference 0 o
abbrev mintAccepts : Acceptor := fun payer d script o =>
  AttestationMintSignerAccepts attestationTerms d script payer o
abbrev burnAccepts : Acceptor := fun payer d script o =>
  AttestationBurnSignerAccepts attestationTerms d script payer 700 o

/-! ## What every row uses -/

/-- The bare output the diversion leaves at the application address. -/
def strayAt (ref : OutRef) : ObservedOutput :=
  ⟨ref, Run.release.applicationCredential, 3, .empty, [], none⟩

theorem diverted_leaves_a_stray (o : Observation) :
    ∃ ref, strayAt ref ∈ (diverted.apply o).outputs := by
  refine ⟨⟨(o.outputs.getLast?.map (·.reference.tx)).getD 0, o.outputs.length⟩, ?_⟩
  simp [Edit.apply, diverted, divert, strayAt]

/-- An output at the application address that the step does not place is neither the payer's
(who is elsewhere) nor placed, so the statement fails. -/
theorem stray_breaks_the_statement {placed : ObservedOutput → Bool} {payer : Address}
    {o : Observation} {ref : OutRef} (member : strayAt ref ∈ o.outputs)
    (elsewhere : payer.paymentCredential ≠ Run.release.applicationCredential)
    (unplaced : placed (strayAt ref) = false) : ¬ NothingButPaymentsOf placed payer o := by
  intro holds
  rcases holds.1 _ member with back | put
  · have same : (strayAt ref).address = payer := by simpa [returnsTo] using back
    exact elsewhere (same ▸ rfl)
  · rw [unplaced] at put; exact Bool.noConfusion put

theorem payout_unplaced (t : CommitmentTerms) (pkh : Nat) (ref : OutRef)
    (elsewhere : pkh ≠ Run.release.applicationCredential) :
    placedPayout t pkh (strayAt ref) = false := by
  unfold placedPayout strayAt
  have : (Run.release.applicationCredential == pkh) = false :=
    beq_eq_false_iff_ne.mpr (Ne.symm elsewhere)
  simp [this]

theorem opening_unplaced (ref : OutRef) :
    (match commitmentTerms.decode (strayAt ref).datum with
      | some facts => placedCommitment commitmentTerms facts (strayAt ref)
      | none => false) = false := by
  split
  · rename_i facts same
    unfold placedCommitment strayAt
    simp [Run.release, commitmentTerms]
  · rfl

/-- A shape's payments row: every payer outside the application refuses the diverted
transaction, whatever it is placing. -/
theorem shape_payments_refused (accepts : Acceptor) (o : Observation) (placed : Address → ObservedOutput → Bool)
    (hold : ∀ payer d script, accepts payer d script o → NothingButPaymentsOf (placed payer) payer o)
    (unplaced : ∀ payer ref, payer.paymentCredential ≠ Run.release.applicationCredential →
      placed payer (strayAt ref) = false)
    (member : ∃ ref, strayAt ref ∈ o.outputs) : PaymentsRefused accepts o := by
  intro other elsewhere d script accepted
  obtain ⟨ref, mem⟩ := member
  exact stray_breaks_the_statement mem elsewhere (unplaced other ref elsewhere) (hold _ _ _ accepted)

theorem shape_scripts_refused (accepts : Acceptor) (o : Observation)
    (hold : ∀ payer d script, accepts payer d script o → OnlyDeploymentScripts d script o)
    (violates : ∀ (d : Scripts) (script : Nat → Bool), Excludes d → script 901 = true →
      ¬ OnlyDeploymentScripts d script o) : ScriptsRefused accepts o :=
  fun d script excluded isScript payer accepted => violates d script excluded isScript (hold _ _ _ accepted)

/-! ## Opening a commitment -/

theorem opening_diverted_refused :
    ShapeRefused openAccepts (fun o => commitmentOpenAccepts commitmentTerms openSeed o = true)
      PaymentsRefused p42 openingObs (diverted.apply openingObs) :=
  ⟨by simp only [openAccepts]; signer_decide, by decide,
    shape_payments_refused openAccepts _
      (fun _ => fun x => match commitmentTerms.decode x.datum with
        | some facts => placedCommitment commitmentTerms facts x
        | none => false)
      (fun _ _ _ a => a.2.1) (fun _ ref _ => opening_unplaced ref) (diverted_leaves_a_stray _)⟩
theorem opening_foreignMint_refused :
    ShapeRefused openAccepts (fun o => commitmentOpenAccepts commitmentTerms openSeed o = true)
      ScriptsRefused p42 openingObs (foreignMint.apply openingObs) :=
  ⟨by simp only [openAccepts]; signer_decide, by decide,
    shape_scripts_refused openAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex _ => foreignMint_violates _ d script ex⟩
theorem opening_foreignSpend_refused :
    ShapeRefused openAccepts (fun o => commitmentOpenAccepts commitmentTerms openSeed o = true)
      ScriptsRefused p42 openingObs (foreignSpend.apply openingObs) :=
  ⟨by simp only [openAccepts]; signer_decide, by decide,
    shape_scripts_refused openAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex is => foreignSpend_violates _ d script ex is⟩
theorem opening_foreignRun_refused :
    ShapeRefused openAccepts (fun o => commitmentOpenAccepts commitmentTerms openSeed o = true)
      ScriptsRefused p42 openingObs (foreignRun.apply openingObs) :=
  ⟨by simp only [openAccepts]; signer_decide, by decide,
    shape_scripts_refused openAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex _ => foreignRun_violates _ d script ex⟩

/-! ## Revealing a commitment -/

theorem reveal_diverted_refused :
    ShapeRefused revealAccepts
      (fun o => commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 o = true)
      PaymentsRefused p9 revealObs (diverted.apply revealObs) :=
  ⟨by simp only [revealAccepts]; signer_decide, by decide,
    shape_payments_refused revealAccepts _
      (fun payer => placedPayout commitmentTerms payer.paymentCredential)
      (fun _ _ _ a => a.2.1) (fun _ ref e => payout_unplaced _ _ ref e) (diverted_leaves_a_stray _)⟩
theorem reveal_foreignMint_refused :
    ShapeRefused revealAccepts
      (fun o => commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 o = true)
      ScriptsRefused p9 revealObs (foreignMint.apply revealObs) :=
  ⟨by simp only [revealAccepts]; signer_decide, by decide,
    shape_scripts_refused revealAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex _ => foreignMint_violates _ d script ex⟩
theorem reveal_foreignSpend_refused :
    ShapeRefused revealAccepts
      (fun o => commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 o = true)
      ScriptsRefused p9 revealObs (foreignSpend.apply revealObs) :=
  ⟨by simp only [revealAccepts]; signer_decide, by decide,
    shape_scripts_refused revealAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex is => foreignSpend_violates _ d script ex is⟩
theorem reveal_foreignRun_refused :
    ShapeRefused revealAccepts
      (fun o => commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 o = true)
      ScriptsRefused p9 revealObs (foreignRun.apply revealObs) :=
  ⟨by simp only [revealAccepts]; signer_decide, by decide,
    shape_scripts_refused revealAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex _ => foreignRun_violates _ d script ex⟩

/-! ## Sweeping an expired commitment -/

theorem sweep_diverted_refused :
    ShapeRefused sweepAccepts
      (fun o => commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 o = true)
      PaymentsRefused p9 sweepObs (diverted.apply sweepObs) :=
  ⟨by simp only [sweepAccepts]; signer_decide, by decide,
    shape_payments_refused sweepAccepts _
      (fun payer => placedPayout commitmentTerms payer.paymentCredential)
      (fun _ _ _ a => a.2.1) (fun _ ref e => payout_unplaced _ _ ref e) (diverted_leaves_a_stray _)⟩
theorem sweep_foreignMint_refused :
    ShapeRefused sweepAccepts
      (fun o => commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 o = true)
      ScriptsRefused p9 sweepObs (foreignMint.apply sweepObs) :=
  ⟨by simp only [sweepAccepts]; signer_decide, by decide,
    shape_scripts_refused sweepAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex _ => foreignMint_violates _ d script ex⟩
theorem sweep_foreignSpend_refused :
    ShapeRefused sweepAccepts
      (fun o => commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 o = true)
      ScriptsRefused p9 sweepObs (foreignSpend.apply sweepObs) :=
  ⟨by simp only [sweepAccepts]; signer_decide, by decide,
    shape_scripts_refused sweepAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex is => foreignSpend_violates _ d script ex is⟩
theorem sweep_foreignRun_refused :
    ShapeRefused sweepAccepts
      (fun o => commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 o = true)
      ScriptsRefused p9 sweepObs (foreignRun.apply sweepObs) :=
  ⟨by simp only [sweepAccepts]; signer_decide, by decide,
    shape_scripts_refused sweepAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex _ => foreignRun_violates _ d script ex⟩

/-! ## Minting an attestation -/

theorem attestationMint_diverted_refused :
    ShapeRefused mintAccepts (fun o => attestationMintAccepts attestationTerms o = true)
      PaymentsRefused p42 mintObs (diverted.apply mintObs) :=
  ⟨by simp only [mintAccepts]; signer_decide, by decide,
    shape_payments_refused mintAccepts _ (fun _ => placesNothing)
      (fun _ _ _ a => a.2.1) (fun _ _ _ => rfl) (diverted_leaves_a_stray _)⟩
theorem attestationMint_foreignMint_refused :
    ShapeRefused mintAccepts (fun o => attestationMintAccepts attestationTerms o = true)
      ScriptsRefused p42 mintObs (foreignMint.apply mintObs) :=
  ⟨by simp only [mintAccepts]; signer_decide, by decide,
    shape_scripts_refused mintAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex _ => foreignMint_violates _ d script ex⟩
theorem attestationMint_foreignSpend_refused :
    ShapeRefused mintAccepts (fun o => attestationMintAccepts attestationTerms o = true)
      ScriptsRefused p42 mintObs (foreignSpend.apply mintObs) :=
  ⟨by simp only [mintAccepts]; signer_decide, by decide,
    shape_scripts_refused mintAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex is => foreignSpend_violates _ d script ex is⟩
theorem attestationMint_foreignRun_refused :
    ShapeRefused mintAccepts (fun o => attestationMintAccepts attestationTerms o = true)
      ScriptsRefused p42 mintObs (foreignRun.apply mintObs) :=
  ⟨by simp only [mintAccepts]; signer_decide, by decide,
    shape_scripts_refused mintAccepts _ (fun _ _ _ a => a.2.2)
      fun d script ex _ => foreignRun_violates _ d script ex⟩

/-! ## Burning an attestation -/

theorem attestationBurn_diverted_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      PaymentsRefused p42 burnChosenObs (diverted.apply burnChosenObs) :=
  ⟨by simp only [burnAccepts]; signer_decide, by decide,
    shape_payments_refused burnAccepts _ (fun _ => placesNothing)
      (fun _ _ _ a => a.2.2.1) (fun _ _ _ => rfl) (diverted_leaves_a_stray _)⟩
theorem attestationBurn_foreignMint_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      ScriptsRefused p42 burnChosenObs (foreignMint.apply burnChosenObs) :=
  ⟨by simp only [burnAccepts]; signer_decide, by decide,
    shape_scripts_refused burnAccepts _ (fun _ _ _ a => a.2.2.2)
      fun d script ex _ => foreignMint_violates _ d script ex⟩
theorem attestationBurn_foreignSpend_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      ScriptsRefused p42 burnChosenObs (foreignSpend.apply burnChosenObs) :=
  ⟨by simp only [burnAccepts]; signer_decide, by decide,
    shape_scripts_refused burnAccepts _ (fun _ _ _ a => a.2.2.2)
      fun d script ex is => foreignSpend_violates _ d script ex is⟩
theorem attestationBurn_foreignRun_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      ScriptsRefused p42 burnChosenObs (foreignRun.apply burnChosenObs) :=
  ⟨by simp only [burnAccepts]; signer_decide, by decide,
    shape_scripts_refused burnAccepts _ (fun _ _ _ a => a.2.2.2)
      fun d script ex _ => foreignRun_violates _ d script ex⟩

/-- The other attestation burnt instead of the chosen one: the validator accepts it, the signer
refuses it (the model's `Burn.another_may_be_burnt_instead`). -/
theorem attestationBurn_another_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      (fun accepts o => ∀ d script, ¬ accepts p42 d script o) p42 burnChosenObs burnOtherObs :=
  ⟨by simp only [burnAccepts]; signer_decide, by decide, fun d script acc =>
    absurd acc.2.1 (by unfold BurnsOnlyChosen; decide)⟩

/-- Both attestations burnt in one transaction: the validator accepts it, the signer refuses it
(the model's `Burn.both_may_be_burnt`, which shows the two burns one after the other). -/
theorem attestationBurn_both_refused :
    ShapeRefused burnAccepts (fun o => attestationBurnAccepts attestationTerms o = true)
      (fun accepts o => ∀ d script, ¬ accepts p42 d script o) p42 burnChosenObs burnBothObs :=
  ⟨by simp only [burnAccepts]; signer_decide, by decide, fun d script acc =>
    absurd acc.2.1 (by unfold BurnsOnlyChosen; decide)⟩

end CardanoKeri.Signer.Shapes
