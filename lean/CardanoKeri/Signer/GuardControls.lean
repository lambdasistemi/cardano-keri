import CardanoKeri.Signer.Controls

/-! # Controls for the guards the first controls did not reach

A campaign that removes each guard of the statements and of the shapes, one at a time, found ten
whose removal no theorem noticed. For each, either a transaction that only that guard refuses (or,
for a guard of the flow, accepts), or the reason that no transaction can tell the guard apart.

* The guards of the placement of the creation, the registration booking, the termination booking
  and the fold's holding are about an output at the index the action names that has the lovelace
  the step places but not its shape or index: the statement must still refuse it.
* The guard of the convictor's payment is exercised only when the payer is not the convictor.
* The guards of a commitment placed by an opening on its credential is exercised by an output at
  another credential that carries the same marker, deposit and datum; the guards on its assets
  and its lovelace are implied by the opening's own check, which fixes the one output at the
  script and is stated in `opening_script_output_is_exact`.
* The guards of the spent commitment's credential and of its datum in a reveal and a sweep are
  exercised by an input at another credential and by an input whose datum the program does not
  decode. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint
open CardanoKeri.Application.Custody CardanoKeri.Signer.Run CardanoKeri.Signer.Shapes
open CardanoKeri.Checkpoint.Examples

/-! ## The application's placements -/

/-- The creation's configuration record at the index the creation names, holding the record's
lovelace, but at a script outside the deployment. -/
def recordStranger : Observation :=
  {openObs with outputs := [genesisState, {record with credential := 901}, locatorOut, cash 99 3 42 6]}

theorem creation_record_shape_is_binding :
    ¬ NothingButPayments i release runGenesis (payerOf 42) recordStranger := by
  signer_decide

/-- The registration's request at the index the booking names, holding the request's lovelace,
but at a script outside the deployment. -/
def requestStranger : Observation :=
  {regObs with outputs := [{request with credential := 901}, regObs.outputs.getD 1 request]}

theorem booking_request_shape_is_binding :
    ¬ NothingButPayments i release runGenesis (payerOf 42) requestStranger := by
  signer_decide

/-- The termination's booked request at the index the booking names, holding its lovelace, but
at a script outside the deployment. -/
def bookedStranger : Observation :=
  {bookObs with outputs := [{bookedRequest with credential := 901}, cash 200 1 7 10]}

theorem termination_request_shape_is_binding :
    ¬ NothingButPayments i release runGenesis (payerOf 7) bookedStranger := by
  signer_decide

/-- The fold's holding, delivered and holding the deposit, but at an index other than the one
the fold names: the holding and the change exchange places. -/
def holdingMoved : Observation :=
  {foldedObs with outputs := [foldedObs.outputs.getD 0 carrier, foldedObs.outputs.getD 2 carrier,
    foldedObs.outputs.getD 1 carrier]}

theorem fold_holding_index_is_binding :
    ¬ NothingButPayments i release runGenesis (payerOf 6) holdingMoved := by
  signer_decide

/-! ## The checkpoint's conviction -/

/-- The conviction with the committed payee as the payer's neighbour: the payer is address 8, the
mint's holder returns to it, and the convictor at address 7 is paid what the flow owes it. -/
def convictionByAnother : Observation :=
  {convictionObs with outputs := [convicted, {cash 105 1 42 6 with datum := .application 801},
    {cash 105 2 7 3 with datum := .application 801},
    {cash 105 3 8 5 with assets := convictionMint.map fun entry => (entry.1, 1)}]}

/-- The payment a conviction owes the convictor is the convictor's, whoever pays: a payer other
than the convictor does not make that payment a stranger's. -/
theorem convictor_is_paid_what_the_flow_owes :
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11
      (payerOf 8) advanced convictFlow (.checkpointConvicted rotatedLive.hash)
      convictionByAnother := by
  signer_decide

/-! ## The commitment steps -/

/-- The opening of the run with a second output at a script outside the deployment, holding the
marker, the deposit and the datum of the commitment. The opening's own check does not see it
(only the outputs at the program's credential are the commitment's). -/
def openingStranger : Observation :=
  {openingObs with outputs := openingObs.outputs ++
    [{commitmentOutput with credential := 901, reference := ⟨31, 5⟩}]}

theorem opening_commitment_credential_is_binding :
    commitmentOpenAccepts commitmentTerms openSeed openingStranger = true ∧
    ¬ CommitmentOpenPaymentsAccepted commitmentTerms scripts isScript p42 openSeed openingStranger := by
  signer_decide

/-- An opening the validator accepts places at the program's credential one output, and that
output holds exactly the marker and the deposit, with the datum it decodes: the guards on the
assets and the lovelace of a placed commitment follow from the opening's own check. -/
theorem opening_script_output_is_exact (t : CommitmentTerms) (seed : OutRef) (o : Observation)
    (accepts : commitmentOpenAccepts t seed o = true) (x : ObservedOutput)
    (member : x ∈ o.outputs) (atScript : x.credential = t.policy) :
    ∃ d, t.decode x.datum = some d ∧ exactAssets x [(⟨t.policy, d.marker⟩, 1)] = true ∧
      x.lovelace = t.deposit := by
  unfold commitmentOpenAccepts at accepts
  have inScript : x ∈ scriptOutputs o t.policy :=
    List.mem_filter.mpr ⟨member, by simpa using atScript⟩
  generalize hs : scriptOutputs o t.policy = outs at accepts inScript
  match outs, accepts, inScript with
  | [out], accepts, inScript =>
    have hx : x = out := List.mem_singleton.mp inScript
    subst hx
    dsimp only at accepts
    cases hd : t.decode x.datum with
    | none => rw [hd] at accepts; exact absurd accepts (by simp)
    | some d =>
      rw [hd] at accepts
      simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at accepts
      exact ⟨d, rfl, accepts.1.2, accepts.2⟩

/-- The reveal of the run with the spent commitment held at a credential other than the
program's. -/
def revealInputElsewhere : Observation :=
  {revealObs with inputs := [{commitmentInput with credential := 901}, payeeFunds]}

theorem reveal_spends_the_program_output :
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealInputElsewhere =
      false := by
  signer_decide

/-- The reveal of the run with the spent commitment carrying a datum the program does not
decode. -/
def revealInputUndecodable : Observation :=
  {revealObs with inputs := [{commitmentInput with datum := .application 801}, payeeFunds]}

theorem reveal_reads_the_commitment_datum :
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealInputUndecodable =
      false := by
  signer_decide

/-- The sweep of the run with the spent commitment held at a credential other than the
program's. -/
def sweepInputElsewhere : Observation :=
  {sweepObs with inputs := [{commitmentInput with credential := 901}, payeeFunds]}

theorem sweep_spends_the_program_output :
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepInputElsewhere =
      false := by
  signer_decide

/-- The sweep of the run with the spent commitment carrying a datum the program does not
decode. -/
def sweepInputUndecodable : Observation :=
  {sweepObs with inputs := [{commitmentInput with datum := .application 801}, payeeFunds]}

theorem sweep_reads_the_commitment_datum :
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepInputUndecodable =
      false := by
  signer_decide

end CardanoKeri.Signer
