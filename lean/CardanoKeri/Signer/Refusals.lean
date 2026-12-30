import CardanoKeri.Signer.CheckpointRun

/-! # The signer refuses every necessity witness, and accepts the honest transaction

The necessity study (`explore/rdf-nothing-but-payments`, commit 2659e018) holds, for each step, a
witness: a transaction the model accepts that breaks one of the two statements. Each row below
states, for one witness, three things:

* the model accepts the altered transaction, at a reachable world, as a ledger step: the witness
  is genuine, not a transaction the model would refuse anyway;
* the signer refuses it, whoever pays and whatever the deployment is (for the foreign scripts:
  for every deployment that does not contain them; for the diverted payment: for every payer
  other than the stray's own address);
* the signer accepts the same transaction without the alteration: a signer that refuses
  everything is not protection.

The rows quantify over the run of `Signer/Run.lean`. For the commitment and attestation steps,
whose transactions are built from the shapes of `Signer/Shapes.lean`, the rows are over the
transactions of `Signer/ShapeRun.lean`; the model accepts nothing about them, so the claim of the
first bullet is that the step's own validator transcription accepts the altered transaction. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody
open CardanoKeri.Checkpoint CardanoKeri.Checkpoint.Examples
open CardanoKeri.Signer.Run

/-! ## The deployment of the run -/

/-- The run's scripts: application (7), state script (8), booking attestation (51), the two
conviction observers (52, 53) and advance attestation (54); the outputs its scripts guard sit at
the application (71), the state script (8) and the checkpoint validator (111). -/
def runScripts : Scripts := ⟨[7, 8, 51, 52, 53, 54], [71, 8, 111]⟩

/-- Which credentials of the run are scripts: its own three and the foreign one. -/
def runScript (credential : Nat) : Bool := [71, 8, 111, 901].contains credential

/-- A deployment none of whose scripts is one of the three foreign ones (the foreign mint's
policy 900, the foreign output's credential 901 and the foreign invoked script 902). -/
def Excludes (d : Scripts) : Prop := 900 ∉ d.policies ∧ 901 ∉ d.addresses ∧ 902 ∉ d.policies

theorem deployment_excludes : Excludes runScripts := by
  unfold Excludes runScripts; decide

/-- The payer whose key is `credential`, with no stake credential. -/
def payerOf (credential : Nat) : Address := ⟨credential, none⟩

/-- Whoever signs, whatever deployment the signer holds: the form of the signer's acceptance as
a relation on the observation, for the claims below to quantify over. -/
abbrev Acceptor := Address → Scripts → (Nat → Bool) → Observation → Prop

/-- Every payer whose address is not the stray's refuses the diversion, under any deployment. -/
def PaymentsRefused (accepts : Acceptor) (altered : Observation) : Prop :=
  ∀ other : Address, other.paymentCredential ≠ release.applicationCredential →
    ∀ (d : Scripts) (script : Nat → Bool), ¬ accepts other d script altered

/-- Every payer, under every deployment that excludes the foreign scripts, refuses the foreign
addition. -/
def ScriptsRefused (accepts : Acceptor) (altered : Observation) : Prop :=
  ∀ (d : Scripts) (script : Nat → Bool), Excludes d → script 901 = true →
    ∀ payer : Address, ¬ accepts payer d script altered

/-- What the run's creation leaves in the registry state (2), the locator (1) and the
configuration record (1). -/
def runGenesis : GenesisAmounts := ⟨2, 1, 1⟩

/-- The application steps' signer acceptance at the run's release. -/
abbrev appAccepts : Acceptor := fun payer d script o =>
  ApplicationSignerAccepts i aenv rp cp release runGenesis d script payer o

/-! ## What every row uses -/

/-- The diverted payment: a bare output of three lovelace at the application's address. -/
def strayOutput (tx index : Nat) : ObservedOutput := ⟨⟨tx, index⟩, 71, 3, .empty, [], none⟩

/-- A bare output at the application address is neither placed nor a refund, so only a payer at
that address could make the statement hold. -/
theorem stray_needs_an_application_payer {o : Observation} {tx index : Nat}
    (at_ : o.outputs[index]? = some (strayOutput tx index))
    (unplaced : o.actions.any (places i release runGenesis o index (strayOutput tx index)) = false)
    (noRefund : isRefund i release o (strayOutput tx index) = false)
    (other : Address) (elsewhere : other.paymentCredential ≠ release.applicationCredential) :
    ¬ NothingButPayments i release runGenesis other o := by
  intro holds
  rcases holds.1 index _ at_ with back | placed | refund
  · have same : (⟨71, none⟩ : Address) = other := by simpa [returnsTo, strayOutput] using back
    exact elsewhere (same ▸ rfl)
  · rw [unplaced] at placed; exact Bool.noConfusion placed
  · rw [noRefund] at refund; exact Bool.noConfusion refund

/-- Every payer whose address is not the application's refuses the transaction that leaves the
stray output there, whatever the deployment. -/
theorem stray_refused {o : Observation} {tx index : Nat}
    (at_ : o.outputs[index]? = some (strayOutput tx index))
    (unplaced : o.actions.any (places i release runGenesis o index (strayOutput tx index)) = false)
    (noRefund : isRefund i release o (strayOutput tx index) = false) :
    PaymentsRefused appAccepts o :=
  fun other elsewhere _ _ accepted =>
    stray_needs_an_application_payer at_ unplaced noRefund other elsewhere accepted.1.2.1

theorem scripts_refused_of {o : Observation}
    (violates : ∀ (d : Scripts) (script : Nat → Bool), Excludes d → script 901 = true →
      ¬ OnlyDeploymentScripts d script o) : ScriptsRefused appAccepts o :=
  fun d script excluded isScript _ accepted => violates d script excluded isScript accepted.1.2.2

theorem foreignMint_violates (o : Observation) (d : Scripts) (script : Nat → Bool)
    (excluded : Excludes d) : ¬ OnlyDeploymentScripts d script (foreignMint.apply o) := by
  intro holds
  refine excluded.1 (holds.1 (alien, 1) ?_)
  simp [Edit.apply, Edit.assets, foreignMint]

theorem foreignSpend_violates (o : Observation) (d : Scripts) (script : Nat → Bool)
    (excluded : Excludes d) (isScript : script 901 = true) :
    ¬ OnlyDeploymentScripts d script (foreignSpend.apply o) := by
  intro holds
  have member : foreignOut ∈ (foreignSpend.apply o).inputs := by
    simp [Edit.apply, foreignSpend]
  exact excluded.2.1 (holds.2.2 foreignOut member isScript)

theorem foreignRun_violates (o : Observation) (d : Scripts) (script : Nat → Bool)
    (excluded : Excludes d) : ¬ OnlyDeploymentScripts d script (foreignRun.apply o) := by
  intro holds
  refine excluded.2.2 (holds.2.1 902 ?_)
  simp [Edit.apply, Edit.assets, foreignRun]

/-! ## The application steps -/

/-- At a reachable world the model accepts `honest`, which the signer accepts, and `altered`,
which the model also accepts as a ledger step and the signer refuses. -/
def ApplicationRefused (clause : Acceptor → Observation → Prop) (payer : Address)
    (before next next' : CandidateWorld) (honest altered : Observation) (fee : Nat) : Prop :=
  Reach before ∧ Reach next ∧ Reach next' ∧
  ValidLedger before next honest fee ∧ ValidLedger before next' altered fee ∧
  appAccepts payer runScripts runScript honest ∧ Accepted altered ∧ clause appAccepts altered

/-- Creating a registry's configuration. -/
theorem createConfiguration_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 42) initWorld genesisWorld
      (genesisAfter (diverted.apply openObs)) openObs (diverted.apply openObs) 0 := by
  refine ⟨initReach, genesisReach, reachGenesis _ (by ledger) (by decide) (by decide) (by decide) (by decide), genesisLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact stray_refused (tx := 99) (index := 4) rfl (by decide) (by decide)
theorem createConfiguration_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) initWorld genesisWorld
      (genesisAfter (foreignMint.apply openObs)) openObs (foreignMint.apply openObs) 0 := by
  refine ⟨initReach, genesisReach, reachGenesis _ (by ledger) (by decide) (by decide) (by decide) (by decide), genesisLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignMint_violates _ d script ex
theorem createConfiguration_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) initWorld genesisWorld
      (genesisAfter (foreignSpend.apply openObs)) openObs (foreignSpend.apply openObs) 0 := by
  refine ⟨initReach, genesisReach, reachGenesis _ (by ledger) (by decide) (by decide) (by decide) (by decide), genesisLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex is => foreignSpend_violates _ d script ex is
theorem createConfiguration_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) initWorld genesisWorld
      (genesisAfter (foreignRun.apply openObs)) openObs (foreignRun.apply openObs) 0 := by
  refine ⟨initReach, genesisReach, reachGenesis _ (by ledger) (by decide) (by decide) (by decide) (by decide), genesisLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignRun_violates _ d script ex

/-- Booking a registration. -/
theorem bookRegistration_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 42) genesisWorld requestWorld
      (after genesisWorld (diverted.apply regObs)) regObs (diverted.apply regObs) 0 := by
  refine ⟨genesisReach, requestReach, reachNeutral genesisReach _ 0 (by ledger) (by decide) (by decide) (by decide), regLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact stray_refused (tx := 100) (index := 2) rfl (by decide) (by decide)
theorem bookRegistration_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) genesisWorld requestWorld
      (after genesisWorld (foreignMint.apply regObs)) regObs (foreignMint.apply regObs) 0 := by
  refine ⟨genesisReach, requestReach, reachNeutral genesisReach _ 0 (by ledger) (by decide) (by decide) (by decide), regLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignMint_violates _ d script ex
theorem bookRegistration_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) genesisWorld requestWorld
      (after genesisWorld (foreignSpend.apply regObs)) regObs (foreignSpend.apply regObs) 0 := by
  refine ⟨genesisReach, requestReach, reachNeutral genesisReach _ 0 (by ledger) (by decide) (by decide) (by decide), regLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex is => foreignSpend_violates _ d script ex is
theorem bookRegistration_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) genesisWorld requestWorld
      (after genesisWorld (foreignRun.apply regObs)) regObs (foreignRun.apply regObs) 0 := by
  refine ⟨genesisReach, requestReach, reachNeutral genesisReach _ 0 (by ledger) (by decide) (by decide) (by decide), regLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignRun_violates _ d script ex

/-- Folding a registration. The registry's fold takes the same altered transaction
(`fold .none … (edit.applyFold foldObs) = true`); the payer is the folder. -/
theorem fold_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 6) requestWorld foldWorld
      (foldAfter requestWorld (diverted.applyFold foldObs)) foldedObs
      (diverted.apply foldedObs) 0 := by
  refine ⟨requestReach, foldReach, reachFold requestReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, foldLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact stray_refused (tx := 102) (index := 3) rfl (by decide) (by decide)
theorem fold_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld foldWorld
      (foldAfter requestWorld (foreignMint.applyFold foldObs)) foldedObs
      (foreignMint.apply foldedObs) 0 := by
  refine ⟨requestReach, foldReach, reachFold requestReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, foldLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignMint_violates _ d script ex
theorem fold_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld foldWorld
      (foldAfter requestWorld (foreignSpend.applyFold foldObs)) foldedObs
      (foreignSpend.apply foldedObs) 0 := by
  refine ⟨requestReach, foldReach, reachFold requestReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, foldLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex is => foreignSpend_violates _ d script ex is
theorem fold_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld foldWorld
      (foldAfter requestWorld (foreignRun.applyFold foldObs)) foldedObs
      (foreignRun.apply foldedObs) 0 := by
  refine ⟨requestReach, foldReach, reachFold requestReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, foldLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignRun_violates _ d script ex

/-- Returning an expired request. The payer is the returner. -/
theorem returnRegistration_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 6) requestWorld (after requestWorld returnObs)
      (after requestWorld (diverted.apply returnObs)) returnObs (diverted.apply returnObs) 0 := by
  refine ⟨requestReach, reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide), reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide), returnLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact stray_refused (tx := 104) (index := 2) rfl (by decide) (by decide)
theorem returnRegistration_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld (after requestWorld returnObs)
      (after requestWorld (foreignMint.apply returnObs)) returnObs
      (foreignMint.apply returnObs) 0 := by
  refine ⟨requestReach, reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide), reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide), returnLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignMint_violates _ d script ex
theorem returnRegistration_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld (after requestWorld returnObs)
      (after requestWorld (foreignSpend.apply returnObs)) returnObs
      (foreignSpend.apply returnObs) 0 := by
  refine ⟨requestReach, reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide), reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide), returnLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex is => foreignSpend_violates _ d script ex is
theorem returnRegistration_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld (after requestWorld returnObs)
      (after requestWorld (foreignRun.apply returnObs)) returnObs
      (foreignRun.apply returnObs) 0 := by
  refine ⟨requestReach, reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide), reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide), returnLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignRun_violates _ d script ex

/-- Booking a termination of a convicted checkpoint. The payer is the booker. -/
theorem bookTermination_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 7) convictionWorld bookingWorld
      (after convictionWorld (diverted.apply bookObs)) bookObs (diverted.apply bookObs) 1 := by
  refine ⟨convictionReach, bookingReach, reachNeutral convictionReach _ 1 (by ledger) (by decide) (by decide) (by decide), bookingLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact stray_refused (tx := 200) (index := 2) rfl (by decide) (by decide)
theorem bookTermination_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 7) convictionWorld bookingWorld
      (after convictionWorld (foreignMint.apply bookObs)) bookObs
      (foreignMint.apply bookObs) 1 := by
  refine ⟨convictionReach, bookingReach, reachNeutral convictionReach _ 1 (by ledger) (by decide) (by decide) (by decide), bookingLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignMint_violates _ d script ex
theorem bookTermination_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 7) convictionWorld bookingWorld
      (after convictionWorld (foreignSpend.apply bookObs)) bookObs
      (foreignSpend.apply bookObs) 1 := by
  refine ⟨convictionReach, bookingReach, reachNeutral convictionReach _ 1 (by ledger) (by decide) (by decide) (by decide), bookingLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex is => foreignSpend_violates _ d script ex is
theorem bookTermination_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 7) convictionWorld bookingWorld
      (after convictionWorld (foreignRun.apply bookObs)) bookObs
      (foreignRun.apply bookObs) 1 := by
  refine ⟨convictionReach, bookingReach, reachNeutral convictionReach _ 1 (by ledger) (by decide) (by decide) (by decide), bookingLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignRun_violates _ d script ex

/-- A terminating fold. The payer is the folder. -/
theorem terminatingFold_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 6) bookingWorld
      (foldAfter bookingWorld terminatingObs)
      (foldAfter bookingWorld (diverted.applyFold terminatingObs)) terminatedObs
      (diverted.apply terminatedObs) 0 := by
  refine ⟨bookingReach, reachFold bookingReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, reachFold bookingReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, terminatingLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact stray_refused (tx := 201) (index := 2) rfl (by decide) (by decide)
theorem terminatingFold_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) bookingWorld
      (foldAfter bookingWorld terminatingObs)
      (foldAfter bookingWorld (foreignMint.applyFold terminatingObs)) terminatedObs
      (foreignMint.apply terminatedObs) 0 := by
  refine ⟨bookingReach, reachFold bookingReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, reachFold bookingReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, terminatingLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignMint_violates _ d script ex
theorem terminatingFold_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) bookingWorld
      (foldAfter bookingWorld terminatingObs)
      (foldAfter bookingWorld (foreignSpend.applyFold terminatingObs)) terminatedObs
      (foreignSpend.apply terminatedObs) 0 := by
  refine ⟨bookingReach, reachFold bookingReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, reachFold bookingReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, terminatingLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex is => foreignSpend_violates _ d script ex is
theorem terminatingFold_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) bookingWorld
      (foldAfter bookingWorld terminatingObs)
      (foldAfter bookingWorld (foreignRun.applyFold terminatingObs)) terminatedObs
      (foreignRun.apply terminatedObs) 0 := by
  refine ⟨bookingReach, reachFold bookingReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, reachFold bookingReach _ 4 (by ledger) List.mem_cons_self (by decide) rfl, terminatingLedger, by ledger, by simp only [appAccepts]; signer_decide, by decide, ?_⟩
  exact scripts_refused_of fun d script ex _ => foreignRun_violates _ d script ex

/-! ## The checkpoint's steps

A checkpoint step is tied to a transaction only by the custody history's
`CarrierHistory.spend`: `SpendAccepted` is its premises. Each row is about one named witness of
`Signer/CheckpointRun.lean`, the transaction the necessity study built for that step, and one
exact alteration of it: the same edit the application's rows use. The row names the transaction
(identity, observation, fee), the spent checkpoint, the successor, the action, the flow, the
state, the history behind it and the payer; nothing is existential but the worlds, which the
ledger's correspondence fixes. -/

/-- A checkpoint row is a journey of one release: the run's genesis, booking and registration
fold are accepted at the terms `p`. -/
def Journey (p : Checkpoint.Params) : Prop :=
  accepted (releaseTerms i rp p) aenv rp p release openObs = true ∧
  accepted (releaseTerms i rp p) aenv rp p release regObs = true ∧
  accepted (releaseTerms i rp p) aenv rp p release foldedObs = true

/-- The signer's acceptance of the witness's step, in the environment `env`, for one deployment
and one payer. -/
def WitnessAccepts (W : CheckpointWitness) (env : SystemEnv) {w w' : CandidateWorld}
    (tx : Transaction w w') (d : Scripts) (script : Nat → Bool) (payer : Address) : Prop :=
  CheckpointSignerAccepts i W.rp W.p env active 11 tx W.s W.old W.out W.action W.now W.flow W.state
    release d script payer

/-- The model's acceptance of the witness's spend, in the environment `env`. -/
def WitnessSpends (W : CheckpointWitness) (env : SystemEnv) {w w' : CandidateWorld}
    (tx : Transaction w w') : Prop :=
  SpendAccepted i W.rp W.p env active 11 tx W.s W.old W.out W.action W.now W.flow W.state

/-- A transaction of the witness's world with the given observation. -/
def IsTransaction (W : CheckpointWitness) {w' : CandidateWorld} (tx : Transaction W.w w')
    (obs : Observation) : Prop :=
  tx.identity = W.identity ∧ tx.observation = obs ∧ tx.fee = W.fee

/-- The witness is reachable: its journey is accepted, its history is the carrier history that
reaches the spent checkpoint, and its world is reachable. -/
def WitnessReaches (W : CheckpointWitness) (env : SystemEnv) : Prop :=
  Journey W.p ∧ CarrierHistory W.p env (releaseTerms i W.rp W.p) active 11 W.edges W.s W.w W.old ∧
    Reach W.w

/-- The signer accepts the witness's transaction, and the model accepts it with three lovelace of
the payer's change left at the application address, in a bare output no step placed; the signer
refuses that for every payer whose address is not the application's, under every deployment. -/
def CheckpointPaymentRefused (W : CheckpointWitness) : Prop :=
  WitnessReaches W W.env ∧
  ∃ (next next' : CandidateWorld) (honest : Transaction W.w next) (altered : Transaction W.w next'),
    IsTransaction W honest W.obs ∧ IsTransaction W altered (diverted.apply W.obs) ∧
    Reach next ∧ Reach next' ∧
    WitnessAccepts W W.env honest runScripts runScript W.payer ∧ WitnessSpends W W.env altered ∧
    ∀ other : Address, other.paymentCredential ≠ release.applicationCredential →
      ∀ (d : Scripts) (script : Nat → Bool), ¬ WitnessAccepts W W.env altered d script other

/-- The signer accepts the witness's transaction, and the model accepts it with the edit's foreign
addition, read in `altEnv` (which sees the foreign mint where the edit adds one); the signer
refuses that for every deployment that does not contain the foreign scripts, whoever pays. -/
def CheckpointScriptRefused (W : CheckpointWitness) (edit : Edit) (altEnv : SystemEnv) : Prop :=
  WitnessReaches W W.env ∧ CarrierHistory W.p altEnv (releaseTerms i W.rp W.p) active 11 W.edges W.s W.w
    W.old ∧
  ∃ (next next0 : CandidateWorld) (altered : Transaction W.w next) (honest : Transaction W.w next0),
    IsTransaction W honest W.obs ∧ IsTransaction W altered (edit.apply W.obs) ∧
    Reach next ∧ WitnessSpends W altEnv altered ∧
    WitnessAccepts W W.env honest runScripts runScript W.payer ∧
    ∀ (d : Scripts) (script : Nat → Bool), Excludes d → script 901 = true →
      ∀ other : Address, ¬ WitnessAccepts W altEnv altered d script other

/-! ## Register

The checkpoint's registration is the registry fold: the history starts at the output the fold
creates, in the transaction the fold is. Each altered fold starts it too, in its own world, and
the signer refuses the altered fold as it refuses any altered fold (the fold rows above). -/

private abbrev start : List (Sys × Sys × ObservedOutput) := [(Sys.init deployment, registered, carrier)]

/-- The checkpoint register row for one altered registry fold: the history it starts is accepted,
and the signer refuses it. -/
def RegisterRefused (clause : Acceptor → Observation → Prop) (edit : Edit) : Prop :=
  Journey Checkpoint.Examples.p ∧
  Reach (foldAfter requestWorld (edit.applyFold foldObs)) ∧
  fold .none i.hash i.code commit release (edit.applyFold foldObs) = true ∧
  accepted (releaseTerms i rp Checkpoint.Examples.p) aenv rp Checkpoint.Examples.p release
    (edit.apply foldedObs) = true ∧
  CarrierHistory Checkpoint.Examples.p Examples.env (releaseTerms i rp Checkpoint.Examples.p) active
    11 start registered (foldAfter requestWorld (edit.applyFold foldObs)) carrier ∧
  clause appAccepts (edit.apply foldedObs)


end CardanoKeri.Signer
