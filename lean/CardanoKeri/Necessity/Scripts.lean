import CardanoKeri.Necessity.Edits

/-! **Only the deployment's scripts is necessary.** For each step of the application the model
accepts, at a reachable world, a transaction that also mints under a foreign policy, spends a
foreign script output or invokes a further foreign script. The application accepts each, the
ledger history takes it, and the statement fails for every deployment that does not contain
the foreign script. Each theorem carries its positive control: the transaction without the
addition satisfies the statement for the run's deployment.

The observation carries no reference script, so that part of the statement is silent here. -/

namespace CardanoKeri.Necessity

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Necessity.History

set_option maxRecDepth 20000
set_option maxHeartbeats 4000000

/-- The run's scripts: application (7), state script (8), booking attestation (51), the two
conviction observers (52, 53) and advance attestation (54); the outputs its scripts guard sit
at the application (71), the state script (8) and the checkpoint validator (111). -/
def runScripts : Scripts := ⟨[7, 8, 51, 52, 53, 54], [71, 8, 111]⟩

/-- Which credentials of the run are scripts: its own three and the foreign one. -/
def runScript (credential : Nat) : Bool := [71, 8, 111, 901].contains credential

/-- A deployment none of whose scripts is one of the three foreign ones. -/
def Excludes (d : Scripts) : Prop := 900 ∉ d.policies ∧ 901 ∉ d.addresses ∧ 902 ∉ d.policies

theorem deployment_excludes : Excludes runScripts := by
  unfold Excludes runScripts; decide

def ScriptNeeded (kind : Application.Action → Bool) (edit : Edit) : Prop :=
  ∃ (before next next' : CandidateWorld) (honest : Observation) (fee : Nat),
    Reach before ∧ Reach next' ∧
    ValidLedger before next honest fee ∧ ValidLedger before next' (edit.apply honest) fee ∧
    Accepted honest ∧ OnlyDeploymentScripts runScripts runScript honest ∧
    Accepted (edit.apply honest) ∧ (edit.apply honest).actions.any kind = true ∧
    (∀ (d : Scripts) (script : Nat → Bool), Excludes d → script 901 = true →
      ¬ OnlyDeploymentScripts d script (edit.apply honest))

/-- The three foreign additions, each on its own. -/
def ScriptNeededAll (kind : Application.Action → Bool) : Prop :=
  ScriptNeeded kind foreignMint ∧ ScriptNeeded kind foreignSpend ∧ ScriptNeeded kind foreignRun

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

private def isCreate : Application.Action → Bool
  | .createConfiguration .. => true
  | _ => false
private def isBooking : Application.Action → Bool
  | .bookRegistration _ => true
  | _ => false
private def isFold : Application.Action → Bool
  | .foldRegistration .. => true
  | _ => false
private def isReturn : Application.Action → Bool
  | .returnRegistration _ => true
  | _ => false
private def isTerminationBooking : Application.Action → Bool
  | .bookTermination .. => true
  | _ => false
private def isTerminatingFold : Application.Action → Bool
  | .foldTermination .. => true
  | _ => false


theorem createConfiguration_admits_foreign_scripts : ScriptNeededAll isCreate := by
  refine ⟨?_, ?_, ?_⟩
  · exact ⟨initWorld, genesisWorld, genesisAfter (foreignMint.apply openObs), openObs, 0,
      initReach,
      reachGenesis _ (by ledger) (by decide) (by decide) (by decide) (by decide),
      genesisLedger, by ledger, openAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignMint_violates _ d script ex⟩
  · exact ⟨initWorld, genesisWorld, genesisAfter (foreignSpend.apply openObs), openObs, 0,
      initReach,
      reachGenesis _ (by ledger) (by decide) (by decide) (by decide) (by decide),
      genesisLedger, by ledger, openAccepted, by decide, by decide, by decide,
      fun d script ex isScript => foreignSpend_violates _ d script ex isScript⟩
  · exact ⟨initWorld, genesisWorld, genesisAfter (foreignRun.apply openObs), openObs, 0,
      initReach,
      reachGenesis _ (by ledger) (by decide) (by decide) (by decide) (by decide),
      genesisLedger, by ledger, openAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignRun_violates _ d script ex⟩

theorem bookRegistration_admits_foreign_scripts : ScriptNeededAll isBooking := by
  refine ⟨?_, ?_, ?_⟩
  · exact ⟨genesisWorld, requestWorld, after genesisWorld (foreignMint.apply regObs), regObs, 0,
      genesisReach,
      reachNeutral genesisReach _ 0 (by ledger) (by decide) (by decide) (by decide),
      regLedger, by ledger, regAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignMint_violates _ d script ex⟩
  · exact ⟨genesisWorld, requestWorld, after genesisWorld (foreignSpend.apply regObs), regObs, 0,
      genesisReach,
      reachNeutral genesisReach _ 0 (by ledger) (by decide) (by decide) (by decide),
      regLedger, by ledger, regAccepted, by decide, by decide, by decide,
      fun d script ex isScript => foreignSpend_violates _ d script ex isScript⟩
  · exact ⟨genesisWorld, requestWorld, after genesisWorld (foreignRun.apply regObs), regObs, 0,
      genesisReach,
      reachNeutral genesisReach _ 0 (by ledger) (by decide) (by decide) (by decide),
      regLedger, by ledger, regAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignRun_violates _ d script ex⟩

theorem fold_admits_foreign_scripts : ScriptNeededAll isFold := by
  refine ⟨?_, ?_, ?_⟩
  · exact ⟨requestWorld, foldWorld, foldAfter requestWorld (foreignMint.applyFold foldObs),
      foldedObs, 0, requestReach,
      reachFold requestReach _ (by ledger) List.mem_cons_self (by decide) rfl,
      foldLedger, by ledger, foldAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignMint_violates _ d script ex⟩
  · exact ⟨requestWorld, foldWorld, foldAfter requestWorld (foreignSpend.applyFold foldObs),
      foldedObs, 0, requestReach,
      reachFold requestReach _ (by ledger) List.mem_cons_self (by decide) rfl,
      foldLedger, by ledger, foldAccepted, by decide, by decide, by decide,
      fun d script ex isScript => foreignSpend_violates _ d script ex isScript⟩
  · exact ⟨requestWorld, foldWorld, foldAfter requestWorld (foreignRun.applyFold foldObs),
      foldedObs, 0, requestReach,
      reachFold requestReach _ (by ledger) List.mem_cons_self (by decide) rfl,
      foldLedger, by ledger, foldAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignRun_violates _ d script ex⟩

theorem return_admits_foreign_scripts : ScriptNeededAll isReturn := by
  refine ⟨?_, ?_, ?_⟩
  · exact ⟨requestWorld, after requestWorld returnObs,
      after requestWorld (foreignMint.apply returnObs), returnObs, 0, requestReach,
      reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide),
      returnLedger, by ledger, returnAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignMint_violates _ d script ex⟩
  · exact ⟨requestWorld, after requestWorld returnObs,
      after requestWorld (foreignSpend.apply returnObs), returnObs, 0, requestReach,
      reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide),
      returnLedger, by ledger, returnAccepted, by decide, by decide, by decide,
      fun d script ex isScript => foreignSpend_violates _ d script ex isScript⟩
  · exact ⟨requestWorld, after requestWorld returnObs,
      after requestWorld (foreignRun.apply returnObs), returnObs, 0, requestReach,
      reachNeutral requestReach _ 0 (by ledger) (by decide) (by decide) (by decide),
      returnLedger, by ledger, returnAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignRun_violates _ d script ex⟩

theorem bookTermination_admits_foreign_scripts : ScriptNeededAll isTerminationBooking := by
  refine ⟨?_, ?_, ?_⟩
  · exact ⟨convictionWorld, bookingWorld, after convictionWorld (foreignMint.apply bookObs),
      bookObs, 1, convictionReach,
      reachNeutral convictionReach _ 1 (by ledger) (by decide) (by decide) (by decide),
      bookingLedger, by ledger, bookAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignMint_violates _ d script ex⟩
  · exact ⟨convictionWorld, bookingWorld, after convictionWorld (foreignSpend.apply bookObs),
      bookObs, 1, convictionReach,
      reachNeutral convictionReach _ 1 (by ledger) (by decide) (by decide) (by decide),
      bookingLedger, by ledger, bookAccepted, by decide, by decide, by decide,
      fun d script ex isScript => foreignSpend_violates _ d script ex isScript⟩
  · exact ⟨convictionWorld, bookingWorld, after convictionWorld (foreignRun.apply bookObs),
      bookObs, 1, convictionReach,
      reachNeutral convictionReach _ 1 (by ledger) (by decide) (by decide) (by decide),
      bookingLedger, by ledger, bookAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignRun_violates _ d script ex⟩

theorem terminatingFold_admits_foreign_scripts : ScriptNeededAll isTerminatingFold := by
  refine ⟨?_, ?_, ?_⟩
  · exact ⟨bookingWorld, foldAfter bookingWorld terminatingObs,
      foldAfter bookingWorld (foreignMint.applyFold terminatingObs), terminatedObs, 0,
      bookingReach, reachFold bookingReach _ (by ledger) List.mem_cons_self (by decide) rfl,
      terminatingLedger, by ledger, terminatingAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignMint_violates _ d script ex⟩
  · exact ⟨bookingWorld, foldAfter bookingWorld terminatingObs,
      foldAfter bookingWorld (foreignSpend.applyFold terminatingObs), terminatedObs, 0,
      bookingReach, reachFold bookingReach _ (by ledger) List.mem_cons_self (by decide) rfl,
      terminatingLedger, by ledger, terminatingAccepted, by decide, by decide, by decide,
      fun d script ex isScript => foreignSpend_violates _ d script ex isScript⟩
  · exact ⟨bookingWorld, foldAfter bookingWorld terminatingObs,
      foldAfter bookingWorld (foreignRun.applyFold terminatingObs), terminatedObs, 0,
      bookingReach, reachFold bookingReach _ (by ledger) List.mem_cons_self (by decide) rfl,
      terminatingLedger, by ledger, terminatingAccepted, by decide, by decide, by decide,
      fun d script ex _ => foreignRun_violates _ d script ex⟩

end CardanoKeri.Necessity
