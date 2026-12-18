import CardanoKeri.Signer.Protection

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
  sorry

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

/-- The application steps' signer acceptance at the run's release. -/
abbrev appAccepts : Acceptor := fun payer d script o =>
  ApplicationSignerAccepts i aenv rp cp release d script payer o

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
  sorry
theorem createConfiguration_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) initWorld genesisWorld
      (genesisAfter (foreignMint.apply openObs)) openObs (foreignMint.apply openObs) 0 := by
  sorry
theorem createConfiguration_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) initWorld genesisWorld
      (genesisAfter (foreignSpend.apply openObs)) openObs (foreignSpend.apply openObs) 0 := by
  sorry
theorem createConfiguration_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) initWorld genesisWorld
      (genesisAfter (foreignRun.apply openObs)) openObs (foreignRun.apply openObs) 0 := by
  sorry

/-- Booking a registration. -/
theorem bookRegistration_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 42) genesisWorld requestWorld
      (after genesisWorld (diverted.apply regObs)) regObs (diverted.apply regObs) 0 := by
  sorry
theorem bookRegistration_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) genesisWorld requestWorld
      (after genesisWorld (foreignMint.apply regObs)) regObs (foreignMint.apply regObs) 0 := by
  sorry
theorem bookRegistration_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) genesisWorld requestWorld
      (after genesisWorld (foreignSpend.apply regObs)) regObs (foreignSpend.apply regObs) 0 := by
  sorry
theorem bookRegistration_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 42) genesisWorld requestWorld
      (after genesisWorld (foreignRun.apply regObs)) regObs (foreignRun.apply regObs) 0 := by
  sorry

/-- Folding a registration. The registry's fold takes the same altered transaction
(`fold .none … (edit.applyFold foldObs) = true`); the payer is the folder. -/
theorem fold_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 6) requestWorld foldWorld
      (foldAfter requestWorld (diverted.applyFold foldObs)) foldedObs
      (diverted.apply foldedObs) 0 := by
  sorry
theorem fold_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld foldWorld
      (foldAfter requestWorld (foreignMint.applyFold foldObs)) foldedObs
      (foreignMint.apply foldedObs) 0 := by
  sorry
theorem fold_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld foldWorld
      (foldAfter requestWorld (foreignSpend.applyFold foldObs)) foldedObs
      (foreignSpend.apply foldedObs) 0 := by
  sorry
theorem fold_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld foldWorld
      (foldAfter requestWorld (foreignRun.applyFold foldObs)) foldedObs
      (foreignRun.apply foldedObs) 0 := by
  sorry

/-- Returning an expired request. The payer is the returner. -/
theorem returnRegistration_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 6) requestWorld (after requestWorld returnObs)
      (after requestWorld (diverted.apply returnObs)) returnObs (diverted.apply returnObs) 0 := by
  sorry
theorem returnRegistration_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld (after requestWorld returnObs)
      (after requestWorld (foreignMint.apply returnObs)) returnObs
      (foreignMint.apply returnObs) 0 := by
  sorry
theorem returnRegistration_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld (after requestWorld returnObs)
      (after requestWorld (foreignSpend.apply returnObs)) returnObs
      (foreignSpend.apply returnObs) 0 := by
  sorry
theorem returnRegistration_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) requestWorld (after requestWorld returnObs)
      (after requestWorld (foreignRun.apply returnObs)) returnObs
      (foreignRun.apply returnObs) 0 := by
  sorry

/-- Booking a termination of a convicted checkpoint. The payer is the booker. -/
theorem bookTermination_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 7) convictionWorld bookingWorld
      (after convictionWorld (diverted.apply bookObs)) bookObs (diverted.apply bookObs) 1 := by
  sorry
theorem bookTermination_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 7) convictionWorld bookingWorld
      (after convictionWorld (foreignMint.apply bookObs)) bookObs
      (foreignMint.apply bookObs) 1 := by
  sorry
theorem bookTermination_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 7) convictionWorld bookingWorld
      (after convictionWorld (foreignSpend.apply bookObs)) bookObs
      (foreignSpend.apply bookObs) 1 := by
  sorry
theorem bookTermination_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 7) convictionWorld bookingWorld
      (after convictionWorld (foreignRun.apply bookObs)) bookObs
      (foreignRun.apply bookObs) 1 := by
  sorry

/-- A terminating fold. The payer is the folder. -/
theorem terminatingFold_diverted_refused :
    ApplicationRefused PaymentsRefused (payerOf 6) bookingWorld
      (foldAfter bookingWorld terminatingObs)
      (foldAfter bookingWorld (diverted.applyFold terminatingObs)) terminatedObs
      (diverted.apply terminatedObs) 0 := by
  sorry
theorem terminatingFold_foreignMint_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) bookingWorld
      (foldAfter bookingWorld terminatingObs)
      (foldAfter bookingWorld (foreignMint.applyFold terminatingObs)) terminatedObs
      (foreignMint.apply terminatedObs) 0 := by
  sorry
theorem terminatingFold_foreignSpend_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) bookingWorld
      (foldAfter bookingWorld terminatingObs)
      (foldAfter bookingWorld (foreignSpend.applyFold terminatingObs)) terminatedObs
      (foreignSpend.apply terminatedObs) 0 := by
  sorry
theorem terminatingFold_foreignRun_refused :
    ApplicationRefused ScriptsRefused (payerOf 6) bookingWorld
      (foldAfter bookingWorld terminatingObs)
      (foldAfter bookingWorld (foreignRun.applyFold terminatingObs)) terminatedObs
      (foreignRun.apply terminatedObs) 0 := by
  sorry

/-! ## The checkpoint's steps

A checkpoint step is tied to a transaction only by the custody history's
`CarrierHistory.spend`: `SpendAccepted` is its premises. Each row has the same form as the
application's, over a spend that the history accepts at a reachable world. -/

/-- A checkpoint row is a journey of one release: the run's genesis, booking and registration
fold are accepted at the terms `p`. -/
def Journey (p : Checkpoint.Params) : Prop :=
  accepted (releaseTerms i p) aenv rp p release openObs = true ∧
  accepted (releaseTerms i p) aenv rp p release regObs = true ∧
  accepted (releaseTerms i p) aenv rp p release foldedObs = true

/-- At a reachable world with a reachable carrier history, the signer accepts a checkpoint spend
(`honest`), and the model accepts the same spend with part of the payer's change left at the
application address (`altered`), which the signer refuses for every payer but that address. -/
def CheckpointPaymentRefused (kind : Checkpoint.Action → Prop) : Prop :=
  ∃ (p : Checkpoint.Params) (env : SystemEnv) (s : Sys)
    (edges : List (Sys × Sys × ObservedOutput)) (w next next' : CandidateWorld)
    (old out : ObservedOutput) (action : Checkpoint.Action) (now : Slot) (flow : Flow)
    (state : Checkpoint.State) (honest : Transaction w next) (altered : Transaction w next')
    (payer : Address) (stray : ObservedOutput),
    kind action ∧ Journey p ∧ CarrierHistory p env (releaseTerms i p) active 11 edges s w old ∧
    Reach w ∧ Reach next ∧ Reach next' ∧
    CheckpointSignerAccepts i p env active 11 honest s old out action now flow state
      runScripts runScript payer ∧
    SpendAccepted i p env active 11 altered s old out action now flow state ∧
    altered.observation.inputs = honest.observation.inputs ∧
    (∃ funding ∈ altered.observation.inputs, funding.address = payer) ∧
    stray ∈ altered.observation.outputs ∧ stray ∈ next'.unspent ∧ stray.address ≠ payer ∧
    plain stray = true ∧ 0 < stray.lovelace ∧
    (∀ other : Address, other.paymentCredential ≠ release.applicationCredential →
      ∀ (d : Scripts) (script : Nat → Bool),
        ¬ CheckpointSignerAccepts i p env active 11 altered s old out action now flow state
          d script other)

/-- The same for the scripts: the model accepts a spend that also carries a foreign addition,
and the signer refuses it for every deployment without the foreign script. The unaltered
observation is the observation of a spend the signer accepts, in an environment `env0` that reads
no foreign mint. -/
def CheckpointScriptRefused (kind : Checkpoint.Action → Prop) (edit : Edit) : Prop :=
  ∃ (p : Checkpoint.Params) (env env0 : SystemEnv) (s : Sys)
    (edges : List (Sys × Sys × ObservedOutput)) (w next next0 : CandidateWorld)
    (old out : ObservedOutput) (action : Checkpoint.Action) (now : Slot) (flow : Flow)
    (state : Checkpoint.State) (altered : Transaction w next) (honest : Transaction w next0)
    (payer : Address),
    kind action ∧ Journey p ∧ CarrierHistory p env (releaseTerms i p) active 11 edges s w old ∧
    Reach w ∧ Reach next ∧
    SpendAccepted i p env active 11 altered s old out action now flow state ∧
    altered.observation = edit.apply honest.observation ∧
    CheckpointSignerAccepts i p env0 active 11 honest s old out action now flow state
      runScripts runScript payer ∧
    (∀ (d : Scripts) (script : Nat → Bool), Excludes d → script 901 = true →
      ∀ other : Address,
        ¬ CheckpointSignerAccepts i p env active 11 altered s old out action now flow state
          d script other)

def isKeep : Checkpoint.Action → Prop := fun a => ∃ sn payee, a = .rotate sn .keep payee
def isDeposit : Checkpoint.Action → Prop := fun a => ∃ sn payee, a = .rotate sn .deposit payee
def isTopUp : Checkpoint.Action → Prop := fun a => ∃ x, a = .topUp x
def isFreeze : Checkpoint.Action → Prop := fun a => ∃ sn payee, a = .freeze sn payee
def isConvict : Checkpoint.Action → Prop := fun a => ∃ payee c, a = .convict payee c

theorem rotateKeep_diverted_refused : CheckpointPaymentRefused isKeep := by sorry
theorem rotateKeep_foreignMint_refused : CheckpointScriptRefused isKeep foreignMint := by sorry
theorem rotateKeep_foreignSpend_refused : CheckpointScriptRefused isKeep foreignSpend := by sorry
theorem rotateKeep_foreignRun_refused : CheckpointScriptRefused isKeep foreignRun := by sorry

theorem rotateDeposit_diverted_refused : CheckpointPaymentRefused isDeposit := by sorry
theorem rotateDeposit_foreignMint_refused : CheckpointScriptRefused isDeposit foreignMint := by sorry
theorem rotateDeposit_foreignSpend_refused : CheckpointScriptRefused isDeposit foreignSpend := by sorry
theorem rotateDeposit_foreignRun_refused : CheckpointScriptRefused isDeposit foreignRun := by sorry

theorem topUp_diverted_refused : CheckpointPaymentRefused isTopUp := by sorry
theorem topUp_foreignMint_refused : CheckpointScriptRefused isTopUp foreignMint := by sorry
theorem topUp_foreignSpend_refused : CheckpointScriptRefused isTopUp foreignSpend := by sorry
theorem topUp_foreignRun_refused : CheckpointScriptRefused isTopUp foreignRun := by sorry

theorem freeze_diverted_refused : CheckpointPaymentRefused isFreeze := by sorry
theorem freeze_foreignMint_refused : CheckpointScriptRefused isFreeze foreignMint := by sorry
theorem freeze_foreignSpend_refused : CheckpointScriptRefused isFreeze foreignSpend := by sorry
theorem freeze_foreignRun_refused : CheckpointScriptRefused isFreeze foreignRun := by sorry

theorem convict_diverted_refused : CheckpointPaymentRefused isConvict := by sorry
theorem convict_foreignMint_refused : CheckpointScriptRefused isConvict foreignMint := by sorry
theorem convict_foreignSpend_refused : CheckpointScriptRefused isConvict foreignSpend := by sorry
theorem convict_foreignRun_refused : CheckpointScriptRefused isConvict foreignRun := by sorry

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
  accepted (releaseTerms i Checkpoint.Examples.p) aenv rp Checkpoint.Examples.p release
    (edit.apply foldedObs) = true ∧
  CarrierHistory Checkpoint.Examples.p Examples.env (releaseTerms i Checkpoint.Examples.p) active
    11 start registered (foldAfter requestWorld (edit.applyFold foldObs)) carrier ∧
  clause appAccepts (edit.apply foldedObs)

theorem register_diverted_refused : RegisterRefused PaymentsRefused diverted := by sorry
theorem register_foreignMint_refused : RegisterRefused ScriptsRefused foreignMint := by sorry
theorem register_foreignSpend_refused : RegisterRefused ScriptsRefused foreignSpend := by sorry
theorem register_foreignRun_refused : RegisterRefused ScriptsRefused foreignRun := by sorry

end CardanoKeri.Signer
