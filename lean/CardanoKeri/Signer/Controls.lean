import CardanoKeri.Signer.ShapeRefusals
import CardanoKeri.Signer.CheckpointRefusals
import CardanoKeri.CheckpointSuspensionWitnesses

/-! # Controls: each guard has a transaction only it refuses

The refusal rows kill the guards the necessity witnesses reach. A guard no witness reaches would
survive its own removal, so each such guard has a small transaction here that only it refuses:
the transaction keeps every other guard true and fails exactly this one. Each theorem is stated
over the concrete run, as an `Observation` that differs from an honest one in one place.

* *Statement controls* are about the two statements.
* *Shape controls* are about the transcribed validator checks of `Signer/Shapes.lean`: the
  transcription's guards are the signer's own premises, and a transcription that accepted too
  much would let a smuggled transaction through as "the step's own". -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint
open CardanoKeri.Application.Custody CardanoKeri.Signer.Run CardanoKeri.Signer.Shapes
open CardanoKeri.Checkpoint.Examples

/-! ## Statement controls -/

/-- The first output of a return pays the refund address one lovelace more than it owes. -/
def returnOverpaid : Observation :=
  {returnObs with outputs := [{cash 104 0 42 17 with datum := .application 802}, cash 104 1 6 10]}
/-- ... one lovelace less than it owes. -/
def returnUnderpaid : Observation :=
  {returnObs with outputs := [{cash 104 0 42 15 with datum := .application 802}, cash 104 1 6 12]}
/-- ... carries a token as well. -/
def returnWithToken : Observation :=
  {returnObs with outputs := [{cash 104 0 42 16 with datum := .application 802, assets := [(alien, 1)]},
    cash 104 1 6 11]}

/-- A refund the return owes must be paid exactly, in a payment naming the request that carries no
token. -/
theorem return_refund_exactness :
    ¬ NothingButPayments i release runGenesis (payerOf 6) returnOverpaid ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) returnUnderpaid ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) returnWithToken := by
  signer_decide

/-- The booking's request output moved from the index its action names. -/
def bookingMisplaced : Observation :=
  {regObs with outputs := regObs.outputs.reverse}

/-- An output is placed at the index the action names, not elsewhere. -/
theorem booking_index_is_binding : ¬ NothingButPayments i release runGenesis (payerOf 42) bookingMisplaced := by
  signer_decide

/-- The fold's holding carries a datum other than the one its approval commits. -/
def foldMisdelivered : Observation :=
  {foldedObs with outputs := foldedObs.outputs.set 1 {carrier with datum := .application 778}}

/-- The holding a fold places is the one its request commits. -/
theorem fold_holding_is_delivered : ¬ NothingButPayments i release runGenesis (payerOf 6) foldMisdelivered := by
  signer_decide

/-- A transaction of the run that also spends a second key input: no script runs for it. -/
def withKeyInput : Observation :=
  {advanceObs with inputs := advanceObs.inputs ++ [cash 95 0 6 10]}

/-- A key input is not a script: the scripts statement does not judge it. -/
theorem key_input_runs_no_script : OnlyDeploymentScripts runScripts runScript withKeyInput := by
  signer_decide

/-- The run's rotation with a payer (5) other than the hunter (6), so that the hunter's payment
is not the payer's own change: the successor, the hunter's payment, the payer's change. -/
def rotationOfFive : Observation :=
  {advanceObs with outputs := [advanced, {cash 103 1 6 1 with datum := .application 800},
    {cash 103 2 5 10 with assets := [(advanceAsset, 1)]}]}
/-- ... with a second output shaped as its successor. -/
def twoSuccessors : Observation :=
  {rotationOfFive with outputs := rotationOfFive.outputs ++ [{advanced with reference := ⟨103, 9⟩}]}
/-- ... with the hunter's payment made twice. -/
def paymentTwice : Observation :=
  {rotationOfFive with outputs := rotationOfFive.outputs ++ [{cash 103 8 6 1 with datum := .application 800}]}
/-- ... with the hunter's payment one lovelace more than the flow. -/
def paymentOver : Observation :=
  {rotationOfFive with outputs := [advanced, {cash 103 1 6 2 with datum := .application 800},
    {cash 103 2 5 9 with assets := [(advanceAsset, 1)]}]}

/-- A checkpoint spend places one successor, and each payment of its flow accounts for one
output of exactly the flow's amount. The first conjunct is the unaltered spend. -/
theorem checkpoint_successor_and_flow_are_exact :
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) rotationOfFive ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) twoSuccessors ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) paymentTwice ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) paymentOver := by
  signer_decide

/-- The return's change at the payer's payment credential, with a stake credential the payer does
not hold. -/
def returnChangeStaked : Observation :=
  {returnObs with outputs := [{cash 104 0 42 16 with datum := .application 802},
    {cash 104 1 6 11 with stakingCredential := some 77}]}

/-- An output returns to the payer only at the payer's full address. -/
theorem payer_means_the_full_address :
    NothingButPayments i release runGenesis (payerOf 6) returnObs ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) returnChangeStaked := by
  signer_decide

/-- The creation's configuration record at an index its action does not name. -/
def createMisplaced : Observation :=
  {openObs with actions := [.createConfiguration seed 3]}

/-- The configuration the creation places is at the index the creation names. -/
theorem creation_index_is_binding :
    ¬ NothingButPayments i release runGenesis (payerOf 42) createMisplaced := by
  signer_decide

/-- A return whose payer is the refund address itself: the refund and more go to the payer, and
the change returns to the payer too. -/
def returnToSelf : Observation :=
  {returnObs with outputs := [cash 104 0 42 17, cash 104 1 42 10]}

/-- What the payer is paid at its own address is not an owed refund to be matched exactly: it is
the payer's own. -/
theorem payer_is_not_owed_itself : NothingButPayments i release runGenesis (payerOf 42) returnToSelf := by
  signer_decide

/-- A fold of the run whose approval is not burnt: it donates exactly the dues, places what the fold
places and runs the deployment's scripts, but the fold consumes the request's approval. The
statements hold of it; the application refuses it. (The fold that donates nothing no longer
serves: the statements fix the donation, so they refuse it.) -/
def foldApprovalKept : Observation :=
  {foldedObs with assets := {foldedObs.assets with mint := [(active, 1)]}, redeemers := 3}

/-- The signer needs the step's own acceptance: the statements alone accept a transaction the
step refuses. -/
theorem signer_needs_the_step :
    NothingButPayments i release runGenesis (payerOf 6) foldApprovalKept ∧
    OnlyDeploymentScripts runScripts runScript foldApprovalKept ∧
    ¬ appAccepts (payerOf 6) runScripts runScript foldApprovalKept := by
  signer_decide

/-- The rotation's successor at another address, holding a further token, or with another datum:
none of these is the successor the state describes. -/
def successorElsewhere : Observation :=
  {rotationOfFive with outputs := [{advanced with credential := 112}] ++ rotationOfFive.outputs.drop 1}
def successorWithToken : Observation :=
  {rotationOfFive with outputs := [{advanced with assets := [(active, 1), (alien, 1)]}] ++
    rotationOfFive.outputs.drop 1}
def successorWrongDatum : Observation :=
  {rotationOfFive with outputs := [{advanced with datum := .application 779}] ++
    rotationOfFive.outputs.drop 1}
/-- The hunter's payment carrying a token. -/
def paymentWithToken : Observation :=
  {rotationOfFive with outputs := [advanced,
    {cash 103 1 6 1 with datum := .application 800, assets := [(alien, 1)]},
    {cash 103 2 5 10 with assets := [(advanceAsset, 1)]}]}

/-- The successor is the one the step's state describes, and a payment carries no token. -/
theorem checkpoint_successor_and_payment_are_exact :
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) successorElsewhere ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) successorWithToken ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) successorWrongDatum ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) paymentWithToken := by
  signer_decide

/-- A release whose ledger form of an address differs from the form outputs are read in. -/
def converting : Interpretation :=
  { i with
    ledgerBytes := fun a => match a with
      | ⟨c, none⟩ => some (c + 1000)
      | ⟨_, some _⟩ => none
    ledgerBytes_injective := by
      rintro ⟨c, _ | s⟩ ⟨c', _ | s'⟩ bytes h h' <;> grind }

/-- A refund paid to the address whose converted form the checkpoint records is accounted, and
the same refund paid to the unconverted number is not. -/
theorem refund_is_read_in_the_flow_form :
    CheckpointNothingButPayments converting release active 11 ⟨7, none⟩ advanced
      { refund := some { addr := 1042, pool := 4 } } .keyUnknown
      (observation (redeemers := 1) [advanced] [{cash 1 0 42 4 with datum := .application 801}] []) ∧
    ¬ CheckpointNothingButPayments converting release active 11 ⟨7, none⟩ advanced
      { refund := some { addr := 1042, pool := 4 } } .keyUnknown
      (observation (redeemers := 1) [advanced] [{cash 1 0 1042 4 with datum := .application 801}] []) := by
  signer_decide

/-- A checkpoint spend whose payments and scripts are those of the run's honest deposit rotation,
under an environment where the controller has not authorised the deposit: the model's step
refuses it, the statements hold of it, and the signer refuses it. -/
def CheckpointStepRequired : Prop :=
  ∃ (p : Checkpoint.Params) (env : SystemEnv) (s : Sys) (w next : CandidateWorld)
    (old out : ObservedOutput) (sn : Nat) (payee : Addr) (now : Slot) (flow : Flow)
    (state : Checkpoint.State) (tx : Transaction w next) (payer : Address),
    Journey p ∧ Reach w ∧ Reach next ∧
    ¬ SpendAccepted i rp p env active 11 tx s old out (.rotate sn .deposit payee) now flow state ∧
    CheckpointNothingButPayments (releaseTerms i rp p) release active 11 payer old flow state tx.observation ∧
    OnlyDeploymentScripts runScripts runScript tx.observation ∧
    ¬ CheckpointSignerAccepts i rp p env active 11 tx s old out (.rotate sn .deposit payee) now flow
      state release runScripts runScript payer

/-- Without the controller's authorisation the deposit rotation is no step of the checkpoint. -/
theorem unauthorised_deposit_is_no_step :
    ¬ SpendAccepted i rp Checkpoint.Examples.p Examples.env active 11
      (⟨103, advanceObs, 0, advanceLedger⟩ : Transaction foldWorld (after foldWorld advanceObs))
      registered carrier advanced (.rotate 1 .deposit 6) 3 depositFlow (.checkpointLive rotatedLive) := by
  intro h
  have step := h.2.2.2.2.1
  cases step <;> contradiction

theorem signer_needs_the_checkpoint_step : CheckpointStepRequired :=
  ⟨Checkpoint.Examples.p, Examples.env, registered, foldWorld, _, carrier, advanced, 1, 6, 3,
    depositFlow, .checkpointLive rotatedLive, ⟨103, advanceObs, 0, advanceLedger⟩, ⟨6, none⟩,
    journey_run, foldReach,
    reachNeutral foldReach advanceObs 0 advanceLedger (by signer_decide) (by signer_decide)
      (by signer_decide),
    unauthorised_deposit_is_no_step, by signer_decide, by signer_decide,
    fun h => unauthorised_deposit_is_no_step h.1⟩

/-! ## Shape controls: opening -/

/-- The mint replaced, the number of redeemers kept: a control that takes a script away states the
number that is left. -/
def withMint (o : Observation) (mint : List (TokenId × Int)) : Observation :=
  {o with assets := {o.assets with mint}}

/-- Each of these opens a commitment except for one guard of the validator. -/
def openingNoSeed : Observation := {openingObs with inputs := [cash 32 0 42 20]}
def openingInterval (lower upper : Nat) : Observation := {openingObs with interval := ⟨lower, upper⟩}
def openingTwoMarkers : Observation :=
  withMint openingObs [(markerToken, 2)]
def openingExtraMint : Observation :=
  withMint openingObs [(markerToken, 1), (⟨61, 531⟩, 1)]
def openingExtraAsset : Observation :=
  {openingObs with outputs := [{commitmentOutput with assets := [(markerToken, 1), (alien, 1)]},
    cash 31 1 42 15]}
def openingWrongDeposit : Observation :=
  {openingObs with outputs := [{commitmentOutput with lovelace := 6}, cash 31 1 42 14]}
def openingTwoOutputs : Observation :=
  {openingObs with outputs := [commitmentOutput, {commitmentOutput with reference := ⟨31, 2⟩},
    cash 31 1 42 10]}
def openingBadDatum : Observation :=
  {openingObs with outputs := [{commitmentOutput with datum := .application 801}, cash 31 1 42 15]}
def openingStaked : Observation :=
  {openingObs with outputs := [{commitmentOutput with stakingCredential := some 77},
    cash 31 1 42 15]}

theorem opening_guards_each_refuse :
    commitmentOpenAccepts commitmentTerms openSeed openingNoSeed = false ∧
    commitmentOpenAccepts commitmentTerms ⟨32, 0⟩ openingNoSeed = false ∧
    commitmentOpenAccepts commitmentTerms openSeed (openingInterval 11 11) = false ∧
    commitmentOpenAccepts commitmentTerms openSeed (openingInterval 10 12) = false ∧
    commitmentOpenAccepts commitmentTerms openSeed openingTwoMarkers = false ∧
    commitmentOpenAccepts commitmentTerms openSeed openingExtraMint = false ∧
    commitmentOpenAccepts commitmentTerms openSeed openingExtraAsset = false ∧
    commitmentOpenAccepts commitmentTerms openSeed openingWrongDeposit = false ∧
    commitmentOpenAccepts commitmentTerms openSeed openingTwoOutputs = false ∧
    commitmentOpenAccepts commitmentTerms openSeed openingBadDatum = false := by
  signer_decide

/-- The validator leaves the stake credential of the commitment output free; the signer does
not (`placedCommitment`). -/
theorem opening_stake_credential_is_the_signers :
    commitmentOpenAccepts commitmentTerms openSeed openingStaked = true ∧
    ¬ CommitmentOpenPaymentsAccepted commitmentTerms scripts isScript p42 openSeed openingStaked := by
  signer_decide

/-! ## Shape controls: reveal and sweep -/

def revealInterval (lower upper : Nat) : Observation := {revealObs with interval := ⟨lower, upper⟩}
def revealNoBurn : Observation := {withMint revealObs [] with redeemers := 1}
def revealBurnTwo : Observation := withMint revealObs [(markerToken, -2)]
def revealMarkerKept : Observation :=
  {revealObs with outputs := [cash 50 0 9 5, {cash 50 1 9 3 with assets := [(markerToken, 1)]}]}
def revealShortPayout : Observation :=
  {revealObs with outputs := [cash 50 0 9 4, cash 50 1 9 4]}
def revealWrongKey : Observation :=
  {revealObs with outputs := [cash 50 0 8 5, cash 50 1 9 3]}
def revealPayoutWithDatum : Observation :=
  {revealObs with outputs := [{cash 50 0 9 5 with datum := .application 1}, cash 50 1 9 3]}
def revealPayoutStaked : Observation :=
  {revealObs with outputs := [{cash 50 0 9 5 with stakingCredential := some 77}, cash 50 1 9 3]}
def revealInputShort : Observation :=
  {revealObs with inputs := [{commitmentInput with lovelace := 4}, payeeFunds]}

theorem reveal_guards_each_refuse :
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 (revealInterval 10 14) = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 (revealInterval 12 22) = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 (revealInterval 13 13) = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealNoBurn = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealBurnTwo = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealMarkerKept = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealShortPayout = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealWrongKey = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealPayoutWithDatum = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealPayoutStaked = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealInputShort = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 7 revealObs = false ∧
    commitmentRevealAccepts commitmentTerms ⟨99, 0⟩ 0 revealObs = false := by
  signer_decide

def sweepInterval (lower upper : Nat) : Observation := {sweepObs with interval := ⟨lower, upper⟩}
def sweepCheckpointMint : Observation := withMint sweepObs [(markerToken, -1), (⟨52, 1⟩, 1)]

theorem sweep_guards_each_refuse :
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 (sweepInterval 20 22) = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 (sweepInterval 22 22) = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepCheckpointMint = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 8 sweepObs = false := by
  signer_decide

/-! ## Shape controls: attestations -/

def refusingTerms : AttestationTerms := {attestationTerms with verdict := fun _ => none}
def otherNameTerms : AttestationTerms := {attestationTerms with verdict := fun _ => some 701}

def mintTwice : Observation := withMint mintObs [(attestationToken 700, 2)]
def mintTwoNames : Observation :=
  withMint mintObs [(attestationToken 700, 1), (attestationToken 701, 1)]
def burnMixed : Observation :=
  withMint burnChosenObs [(attestationToken 700, -1), (attestationToken 701, 1)]
def burnNothing : Observation := {withMint burnChosenObs [] with redeemers := 0}

theorem attestation_guards_each_refuse :
    attestationMintAccepts refusingTerms mintObs = false ∧
    attestationMintAccepts otherNameTerms mintObs = false ∧
    attestationMintAccepts attestationTerms mintTwice = false ∧
    attestationMintAccepts attestationTerms mintTwoNames = false ∧
    attestationBurnAccepts attestationTerms burnMixed = false ∧
    attestationBurnAccepts attestationTerms burnNothing = false := by
  signer_decide


/-! ## Statement controls: a placed output holds exactly the amount the step places

A surplus left in a placed output is value that left the payer's hands and that the step did not
place. Each variant below moves one lovelace between a placed output and the payer's change, so
that the ledger's balance is unchanged: the statements must tell it apart from the honest one. -/


/-- The lovelace of the output at `index` set to `lovelace`. -/
def withLovelace (o : Observation) (index lovelace : Nat) : Observation :=
  {o with outputs := o.outputs.zipIdx.map fun (x, k) => if k == index then {x with lovelace} else x}

/-- The booking's request holds one lovelace more than the booking places, the change one less. -/
def requestOver : Observation :=
  {regObs with outputs := [{request with lovelace := 18}, {cash 100 1 42 12 with assets := [(bookingAttestation, 1)]}]}
/-- ... one lovelace less. -/
def requestUnder : Observation :=
  {regObs with outputs := [{request with lovelace := 16}, {cash 100 1 42 14 with assets := [(bookingAttestation, 1)]}]}
/-- The fold's holding holds one lovelace more than the deposit. -/
def holdingOver : Observation := withLovelace (withLovelace foldedObs 1 15) 2 10
/-- The fold's new state output holds one lovelace more than the state output it spends. -/
def stateOver : Observation := withLovelace (withLovelace foldedObs 0 3) 2 10
/-- The termination's request holds one lovelace more than the booking places. -/
def terminationRequestOver : Observation :=
  {bookObs with outputs := [{bookedRequest with lovelace := 4}, cash 200 1 7 9]}
/-- The terminating fold's new state output holds one lovelace more than the one it spends. -/
def terminatingStateOver : Observation := withLovelace (withLovelace terminatedObs 0 3) 1 10
/-- The termination's request at an index its action does not name. -/
def terminationMisplaced : Observation :=
  {bookObs with actions := [.bookTermination convicted.reference 1 rid 11]}
/-- The creation's configuration record, state output and locator each hold one lovelace more than
the creation states. -/
def recordOver : Observation :=
  {openObs with outputs := [genesisState, {record with lovelace := 2}, locatorOut, cash 99 3 42 5]}
def genesisStateOver : Observation :=
  {openObs with outputs := [{genesisState with lovelace := 3}, record, locatorOut, cash 99 3 42 5]}
def locatorOver : Observation :=
  {openObs with outputs := [genesisState, record, {locatorOut with lovelace := 2}, cash 99 3 42 5]}
/-- The creation's locator carries a stake credential. -/
def locatorStaked : Observation :=
  {openObs with outputs := [genesisState, record, {locatorOut with stakingCredential := some 77},
    cash 99 3 42 6]}
/-- The creation's state output carries a stake credential. -/
def genesisStateStaked : Observation :=
  {openObs with outputs := [{genesisState with stakingCredential := some 77}, record, locatorOut,
    cash 99 3 42 6]}

/-- A placed output holds exactly the lovelace its step places. -/
theorem application_amounts_are_exact :
    ¬ NothingButPayments i release runGenesis (payerOf 42) requestOver ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) requestUnder ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) holdingOver ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) stateOver ∧
    ¬ NothingButPayments i release runGenesis (payerOf 7) terminationRequestOver ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) terminatingStateOver ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) recordOver ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) genesisStateOver ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) locatorOver := by
  signer_decide

/-- The registry's own outputs have no stake credential, and each branch of the termination
places its own output at its own index. -/
theorem registry_outputs_have_no_stake_credential_and_termination_is_placed :
    ¬ NothingButPayments i release runGenesis (payerOf 42) locatorStaked ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) genesisStateStaked ∧
    ¬ NothingButPayments i release runGenesis (payerOf 7) terminationMisplaced ∧
    NothingButPayments i release runGenesis (payerOf 7) bookObs ∧
    NothingButPayments i release runGenesis (payerOf 6) terminatedObs := by
  signer_decide

/-! ## Statement controls: a checkpoint's successor holds exactly what its state holds

The top-up of two lovelace from ten: the successor holds 16 (the state's `heldValue`) and the
payer gets 8 back. A successor of 17 with change 7 is the same ledger and the payer is short one
lovelace. -/

def topUpOver : Observation :=
  {topUpObs with outputs := [{toppedUp with lovelace := 17}, cash 103 1 6 7]}
def topUpUnder : Observation :=
  {topUpObs with outputs := [{toppedUp with lovelace := 15}, cash 103 1 6 9]}

theorem checkpoint_successor_value_is_exact :
    CheckpointNothingButPayments (releaseTerms i topUpWitness.rp topUpWitness.p) release active 11 topUpWitness.payer
      topUpWitness.old topUpWitness.flow topUpWitness.state topUpWitness.obs ∧
    ¬ CheckpointNothingButPayments (releaseTerms i topUpWitness.rp topUpWitness.p) release active 11
      topUpWitness.payer topUpWitness.old topUpWitness.flow topUpWitness.state topUpOver ∧
    ¬ CheckpointNothingButPayments (releaseTerms i topUpWitness.rp topUpWitness.p) release active 11
      topUpWitness.payer topUpWitness.old topUpWitness.flow topUpWitness.state topUpUnder := by
  signer_decide

/-! ## Script controls: each leg refuses alone

`foreignMint` adds the foreign policy to the mint and to the invoked scripts together, so the
invoked leg also refuses it. These add one leg at a time. -/

/-- A foreign token minted, its policy not among the invoked scripts. -/
def mintAlone : Observation :=
  {advanceObs with assets := {advanceObs.assets with mint := advanceObs.assets.mint ++ [(alien, 1)]}}
/-- A foreign script invoked, nothing minted. -/
def invokedAlone : Observation :=
  {advanceObs with assets := {advanceObs.assets with invoked := advanceObs.assets.invoked ++ [902]}}
/-- A foreign script output spent, nothing else. -/
def spentAlone : Observation :=
  {advanceObs with inputs := advanceObs.inputs ++ [foreignOut]}

theorem each_script_leg_refuses_alone :
    OnlyDeploymentScripts runScripts runScript advanceObs ∧
    ¬ OnlyDeploymentScripts runScripts runScript mintAlone ∧
    ¬ OnlyDeploymentScripts runScripts runScript invokedAlone ∧
    ¬ OnlyDeploymentScripts runScripts runScript spentAlone := by
  signer_decide

/-! ## Shape controls: the guards the first controls leave to the others -/

def secondMarker : TokenId := ⟨61, 531⟩

/-- Reveal: a second marker name burnt with the first (the whole mint is the one marker, not a
mint that contains it). -/
def revealBurnTwoNames : Observation := withMint revealObs [(markerToken, -1), (secondMarker, -1)]
/-- Reveal: the payout carries a token that is not the marker. -/
def revealPayoutWithToken : Observation :=
  {revealObs with outputs := [{cash 50 0 9 5 with assets := [(alien, 1)]}, cash 50 1 9 3]}
/-- Reveal: the spent commitment holds a token besides its marker. -/
def revealInputWithToken : Observation :=
  {revealObs with inputs := [{commitmentInput with assets := [(markerToken, 1), (alien, 1)]}, payeeFunds]}

/-- Sweep: no burn; two burnt; a second name burnt; the marker kept in an output; a payout
carrying a token; the spent commitment holding a token besides its marker. -/
def sweepNoBurn : Observation := {withMint sweepObs [] with redeemers := 1}
def sweepBurnTwo : Observation := withMint sweepObs [(markerToken, -2)]
def sweepBurnTwoNames : Observation := withMint sweepObs [(markerToken, -1), (secondMarker, -1)]
def sweepMarkerKept : Observation :=
  {sweepObs with outputs := [cash 51 0 9 5, {cash 51 1 9 3 with assets := [(markerToken, 1)]}]}
def sweepPayoutWithToken : Observation :=
  {sweepObs with outputs := [{cash 51 0 9 5 with assets := [(alien, 1)]}, cash 51 1 9 3]}
def sweepInputWithToken : Observation :=
  {sweepObs with inputs := [{commitmentInput with assets := [(markerToken, 1), (alien, 1)]}, payeeFunds]}
def sweepPayoutShort : Observation := {sweepObs with outputs := [cash 51 0 9 4, cash 51 1 9 4]}
def sweepPayoutWithDatum : Observation :=
  {sweepObs with outputs := [{cash 51 0 9 5 with datum := .application 1}, cash 51 1 9 3]}

theorem reveal_and_sweep_guards_each_refuse_alone :
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealBurnTwoNames = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealPayoutWithToken = false ∧
    commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealInputWithToken = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepNoBurn = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepBurnTwo = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepBurnTwoNames = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepMarkerKept = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepPayoutWithToken = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepInputWithToken = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepPayoutShort = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepPayoutWithDatum = false := by
  signer_decide

/-! ## Acceptance controls: each family's signer acceptance needs the step's own check

For each family a transaction the two statements accept and the step's own check refuses, so that
a signer acceptance without the step's conjunct would accept it. The attestation burn has no such
transaction: `BurnsOnlyChosen` (the whole mint is the one negative entry) implies the validator's
check (`attestationBurnAccepts`), so the step's conjunct is redundant there and kept as the
transcription of the validator. -/

/-- Both statements hold of `o` for the family whose placement is `placed`. -/
def StatementsHold (d : Scripts) (script : Nat → Bool) (placed : ObservedOutput → Bool)
    (payer : Address) (o : Observation) : Prop :=
  NothingButPaymentsOf placed payer o ∧ OnlyDeploymentScripts d script o

def openingPlaced : ObservedOutput → Bool := fun x => match commitmentTerms.decode x.datum with
  | some facts => placedCommitment commitmentTerms facts x
  | none => false

theorem each_family_needs_its_step :
    (StatementsHold scripts isScript openingPlaced p42 openingTwoMarkers ∧
      commitmentOpenAccepts commitmentTerms openSeed openingTwoMarkers = false ∧
      ¬ CommitmentOpenPaymentsAccepted commitmentTerms scripts isScript p42 openSeed openingTwoMarkers) ∧
    (StatementsHold scripts isScript (placedPayout commitmentTerms 9) p9 revealNoBurn ∧
      commitmentRevealAccepts commitmentTerms commitmentInput.reference 0 revealNoBurn = false ∧
      ¬ CommitmentRevealSignerAccepts commitmentTerms scripts isScript p9
        commitmentInput.reference 0 revealNoBurn) ∧
    (StatementsHold scripts isScript (placedPayout commitmentTerms 9) p9 sweepNoBurn ∧
      commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepNoBurn = false ∧
      ¬ CommitmentSweepSignerAccepts commitmentTerms scripts isScript p9
        commitmentInput.reference 0 sweepNoBurn) ∧
    (StatementsHold scripts isScript placesNothing p42 mintTwice ∧
      attestationMintAccepts attestationTerms mintTwice = false ∧
      ¬ AttestationMintSignerAccepts attestationTerms scripts isScript p42 mintTwice) := by
  unfold StatementsHold
  signer_decide

/-- The burn's two statements and `BurnsOnlyChosen` imply the validator's check. -/
theorem burns_only_chosen_implies_the_validator (t : AttestationTerms) (chosen : Nat)
    (o : Observation) (h : BurnsOnlyChosen t chosen o) : attestationBurnAccepts t o = true := by
  unfold BurnsOnlyChosen at h
  simp [attestationBurnAccepts, mintUnder, allBurns, h]

/-- A foreign mint beside a burn is refused by `BurnsOnlyChosen` already: the mint leg of the
scripts statement is redundant on a burn. The invoked and spent legs are not: the rows
`attestationBurn_foreignRun_refused` and `attestationBurn_foreignSpend_refused` need them. -/
def burnWithForeignMint : Observation := withMint burnChosenObs [(attestationToken 700, -1), (alien, 1)]

theorem burn_mint_leg_is_redundant :
    ¬ BurnsOnlyChosen attestationTerms 700 burnWithForeignMint ∧
    ¬ OnlyDeploymentScripts scripts isScript burnWithForeignMint := by
  signer_decide


/-! ## The honest transactions of the shapes balance, tokens included

A burn of one attestation out of two returns the other to its holder: every token is conserved
(the model's `Burn.trace`, and Singular's `History` conservation). A signer that refuses every
genuine chosen-only burn would otherwise pass the refusal rows for the wrong reason. -/

theorem honest_shape_transactions_balance :
    balancedB openingObs 0 = true ∧ balancedB revealObs 0 = true ∧ balancedB sweepObs 0 = true ∧
    balancedB mintObs 0 = true ∧ balancedB burnChosenObs 0 = true ∧
    balancedB burnOtherObs 0 = true ∧ balancedB burnBothObs 0 = true := by
  signer_decide


/-! ## Statement controls: the registry's own outputs are the registry's -/

/-- The creation's state output at another script, with another datum; the locator with another
datum, at another script, carrying a further token. -/
def genesisStateElsewhere : Observation :=
  {openObs with outputs := [{genesisState with credential := 9}, record, locatorOut, cash 99 3 42 6]}
def genesisStateWrongDatum : Observation :=
  {openObs with outputs := [{genesisState with datum := .application 5}, record, locatorOut,
    cash 99 3 42 6]}
def locatorElsewhere : Observation :=
  {openObs with outputs := [genesisState, record, {locatorOut with credential := 9}, cash 99 3 42 6]}
def locatorWrongDatum : Observation :=
  {openObs with outputs := [genesisState, record, {locatorOut with datum := .locator ⟨1, 1⟩ 7},
    cash 99 3 42 6]}
def locatorWithToken : Observation :=
  {openObs with outputs := [genesisState, record,
    {locatorOut with assets := locatorOut.assets ++ [(alien, 1)]}, cash 99 3 42 6]}

theorem registry_outputs_are_exact :
    ¬ NothingButPayments i release runGenesis (payerOf 42) genesisStateElsewhere ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) genesisStateWrongDatum ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) locatorElsewhere ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) locatorWrongDatum ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) locatorWithToken := by
  signer_decide


/-! ## Statement controls: the economics are the release's own, and the fold counts its own tokens

A release whose registry holds three lovelace of checkpoint carrier (`Mc = 3`) and not the
example's four: a top-up of two from ten leaves 15 in the successor and returns 8; the example's
16 with change 7 is refused, and so is the example's honest 16 with change 8. -/

/-- The registry terms of a release whose checkpoint carrier is three lovelace. -/
def threeLovelaceRegistry : CardanoKeri.Registry.Params := {CardanoKeri.Registry.Examples.p with Mc := 3}

/-- The spent checkpoint of that release holds 13: carrier 3, deposit 3, bond 2, pool 5. -/
def carrierOfThree : ObservedOutput := {carrier with lovelace := 13}

/-- The top-up of two from ten: successor 15, change 8. -/
def topUpOfThree : Observation :=
  observation (redeemers := 1) [carrierOfThree, relayerFunds] [{toppedUp with lovelace := 15}, cash 103 1 6 8] []
/-- ... the example's amounts: successor 16, change 8, and successor 16, change 7. -/
def topUpOfThreeAtFour : Observation :=
  observation (redeemers := 1) [carrierOfThree, relayerFunds] [toppedUp, cash 103 1 6 7] []

theorem checkpoint_amounts_are_the_releases_own :
    CheckpointNothingButPayments (releaseTerms i threeLovelaceRegistry topUpWitness.p) release active 11
      topUpWitness.payer carrierOfThree topUpWitness.flow topUpWitness.state topUpOfThree ∧
    ¬ CheckpointNothingButPayments (releaseTerms i threeLovelaceRegistry topUpWitness.p) release active 11
      topUpWitness.payer carrierOfThree topUpWitness.flow topUpWitness.state topUpOfThreeAtFour ∧
    ¬ CheckpointNothingButPayments (releaseTerms i threeLovelaceRegistry topUpWitness.p) release active 11
      topUpWitness.payer carrierOfThree topUpWitness.flow topUpWitness.state topUpWitness.obs := by
  signer_decide

/-- A token of no policy of the deployment, carried in from the folder's funding input. -/
def unrelatedToken : TokenId := ⟨33, 1⟩

/-- The fold whose funding input carries the unrelated token, which the folder takes into the
holding beside the active token. -/
def foldHoldingWithToken : Observation :=
  {foldedObs with
    inputs := foldedObs.inputs.map fun x =>
      if x.reference == folderFunds.reference then {x with assets := [(unrelatedToken, 1)]} else x,
    outputs := foldedObs.outputs.zipIdx.map fun (x, k) =>
      if k == 1 then {x with assets := x.assets ++ [(unrelatedToken, 1)]} else x}
/-- ... which the folder takes back into its own change. -/
def foldChangeWithToken : Observation :=
  {foldedObs with
    inputs := foldedObs.inputs.map fun x =>
      if x.reference == folderFunds.reference then {x with assets := [(unrelatedToken, 1)]} else x,
    outputs := foldedObs.outputs.zipIdx.map fun (x, k) =>
      if k == 2 then {x with assets := [(unrelatedToken, 1)]} else x}

/-- The holding a fold places carries the active token and nothing else: a token the folder
brings in is the folder's, and stays the folder's when it returns to the folder. -/
theorem fold_holding_carries_only_its_own_token :
    ¬ NothingButPayments i release runGenesis (payerOf 6) foldHoldingWithToken ∧
    NothingButPayments i release runGenesis (payerOf 6) foldChangeWithToken := by
  signer_decide

/-- A state output that is not the registry's: one at the state credential holding another
registry's token and a different amount, spent first; and one holding the registry's token at
another credential. The fold's new state output holds what the registry's own state output held. -/
def decoyState (credential : Nat) (assets : List (TokenId × Nat)) (lovelace : Nat) : ObservedOutput :=
  ⟨⟨77, 0⟩, credential, lovelace, .root 0, assets, none⟩
def foldWithDecoyToken : Observation :=
  {foldedObs with inputs := decoyState 8 [(unrelatedToken, 1)] 9 :: foldedObs.inputs}
def foldWithTokenElsewhere : Observation :=
  {foldedObs with inputs := decoyState 9 [(rid, 1)] 9 :: foldedObs.inputs}

theorem registry_state_is_selected_by_credential_and_token :
    NothingButPayments i release runGenesis (payerOf 6) foldWithDecoyToken ∧
    NothingButPayments i release runGenesis (payerOf 6) foldWithTokenElsewhere := by
  signer_decide

/-- The creation's state output carries a token besides the registry's. -/
def genesisStateWithToken : Observation :=
  {openObs with outputs := [{genesisState with assets := genesisState.assets ++ [(alien, 1)]}, record,
    locatorOut, cash 99 3 42 6]}

theorem registry_state_holds_only_the_registry_token :
    ¬ NothingButPayments i release runGenesis (payerOf 42) genesisStateWithToken := by
  signer_decide

/-! ## Shape controls: the sweep's deposit, reference and payout index -/

def sweepInputShort : Observation :=
  {sweepObs with inputs := [{commitmentInput with lovelace := 4}, payeeFunds]}

theorem sweep_deposit_reference_and_index_each_refuse :
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepObs = true ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 0 9 sweepInputShort = false ∧
    commitmentSweepAccepts commitmentTerms ⟨99, 0⟩ 0 9 sweepObs = false ∧
    commitmentSweepAccepts commitmentTerms commitmentInput.reference 7 9 sweepObs = false := by
  signer_decide


/-! ## Donation controls: the donation is exactly the step's dues

The statements fix the treasury donation to the dues of the step (`requiredTreasury` for an
application transaction, the flow's donation for a checkpoint spend, zero for every other step). A
donation of one lovelace more or less is refused, and so is any donation by a step that owes
none. -/

/-- The run's fold donating one lovelace more than its dues. -/
def foldOverDonated : Observation := {foldedObs with donation := foldedObs.donation + 1}
/-- ... one lovelace less. -/
def foldUnderDonated : Observation := {foldedObs with donation := foldedObs.donation - 1}
/-- The run's terminating fold donating one lovelace more than its dues. -/
def terminatedOverDonated : Observation := {terminatedObs with donation := terminatedObs.donation + 1}
/-- A booking, which owes the treasury nothing, that donates. -/
def bookingDonating : Observation := {regObs with donation := 1}
/-- A return, which owes the treasury nothing, that donates. -/
def returnDonating : Observation := {returnObs with donation := 1}

/-- A fold donates exactly its dues: the honest fold passes, one more lovelace and one less are
refused, and so is the fold that donates nothing. -/
theorem fold_donation_is_exactly_the_dues :
    NothingButPayments i release runGenesis (payerOf 6) foldedObs ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) foldOverDonated ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) foldUnderDonated ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) {foldedObs with donation := 0} := by
  signer_decide

/-- A terminating fold donates exactly its termination dues. -/
theorem terminating_fold_donation_is_exactly_the_dues :
    NothingButPayments i release runGenesis (payerOf 6) terminatedObs ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) terminatedOverDonated := by
  signer_decide

/-- An application step that owes nothing donates nothing. -/
theorem application_step_without_dues_donates_nothing :
    NothingButPayments i release runGenesis (payerOf 42) regObs ∧
    ¬ NothingButPayments i release runGenesis (payerOf 42) bookingDonating ∧
    NothingButPayments i release runGenesis (payerOf 6) returnObs ∧
    ¬ NothingButPayments i release runGenesis (payerOf 6) returnDonating := by
  signer_decide

/-- A checkpoint spend donates what its flow donates: an ordinary flow, nothing. -/
theorem checkpoint_spend_donates_nothing :
    CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) rotationOfFive ∧
    ¬ CheckpointNothingButPayments (releaseTerms i rp Checkpoint.Examples.p) release active 11 (payerOf 5)
        carrier rotatedFlow (.checkpointLive rotatedLive) {rotationOfFive with donation := 1} := by
  signer_decide

/-- The commitment and attestation steps owe the treasury nothing: each honest step passes and the
same step donating one lovelace is refused. -/
theorem commitment_and_attestation_steps_donate_nothing :
    (CommitmentOpenPaymentsAccepted commitmentTerms scripts isScript p42 openSeed openingObs ∧
      ¬ CommitmentOpenPaymentsAccepted commitmentTerms scripts isScript p42 openSeed
        {openingObs with donation := 1}) ∧
    (CommitmentRevealSignerAccepts commitmentTerms scripts isScript p9 commitmentInput.reference 0
        revealObs ∧
      ¬ CommitmentRevealSignerAccepts commitmentTerms scripts isScript p9
        commitmentInput.reference 0 {revealObs with donation := 1}) ∧
    (CommitmentSweepSignerAccepts commitmentTerms scripts isScript p9 commitmentInput.reference 0
        sweepObs ∧
      ¬ CommitmentSweepSignerAccepts commitmentTerms scripts isScript p9
        commitmentInput.reference 0 {sweepObs with donation := 1}) ∧
    (AttestationMintSignerAccepts attestationTerms scripts isScript p42 mintObs ∧
      ¬ AttestationMintSignerAccepts attestationTerms scripts isScript p42 {mintObs with donation := 1}) ∧
    (AttestationBurnSignerAccepts attestationTerms scripts isScript p42 700 burnChosenObs ∧
      ¬ AttestationBurnSignerAccepts attestationTerms scripts isScript p42 700
        {burnChosenObs with donation := 1}) := by
  signer_decide

/-- A refutation of a suspension claim donates the treasury amount of the recorded stake and no
more: the flow of the model's refutation (`refutedFlow`) donates 7, the transaction that donates 7
passes, and one lovelace more is refused. The signer accepts no suspended spend yet, so the
statement is the clause itself over the suspended flow's donation (`SFlow.donation`, the field
`flowDonation` reads for an ordinary flow). -/
def refutationDonating (donation : Nat) : Observation :=
  observation (redeemers := 3) [carrier] [advanced] [] (donation := donation)

theorem refutation_donates_its_treasury_amount :
    DonationIs (Checkpoint.Suspension.Witnesses.refutedFlow 5).donation (refutationDonating 7) ∧
    ¬ DonationIs (Checkpoint.Suspension.Witnesses.refutedFlow 5).donation (refutationDonating 8) ∧
    ¬ DonationIs (Checkpoint.Suspension.Witnesses.refutedFlow 5).donation (refutationDonating 6) := by
  signer_decide

end CardanoKeri.Signer
