import CardanoKeri.Signer.Refusals

/-! # The signer refuses each checkpoint witness's alterations

Each row of `Signer/Refusals.lean` for the checkpoint's steps is proved here, from the necessity
study's pieces (`explore/rdf-nothing-but-payments`, `Necessity/Steps.lean` at 2659e018):

* the paths: the carrier history that reaches each spent checkpoint, built from the custody
  history's own constructors;
* the spends: the premises of `CarrierHistory.spend` for each witness's transaction, in the
  environment each row reads it in;
* the two assemblies, one for a diverted payment and one for a foreign script, which turn those
  pieces into the row.

Nothing here weakens the model's acceptance: each spend is an inhabitant of `SpendAccepted`. -/

set_option autoImplicit false
set_option maxRecDepth 20000
set_option maxHeartbeats 4000000

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody
open CardanoKeri.Checkpoint CardanoKeri.Checkpoint.Examples
open CardanoKeri.Registry.Examples (registration)
open CardanoKeri.Signer.Run

theorem journey_run : Journey Checkpoint.Examples.p := by unfold Journey; decide

theorem journey_drain : Journey p5 := by unfold Journey; decide

/-! ## The paths to each step -/

theorem registeredPath (p : Checkpoint.Params) (env : SystemEnv)
    (event : RegistrationEvent p env (Sys.init deployment) registered) :
    CarrierHistory p env (releaseTerms i rp p) active 11 startEdges registered foldWorld carrier :=
  .register (.init deployment) event rfl (origin := origin) rfl (live := live) rfl
    ⟨102, foldedObs, 0, foldLedger⟩ rfl ⟨rfl, rfl⟩ ⟨rfl, rfl⟩

theorem registrationEvent (p : Checkpoint.Params) (env : SystemEnv)
    (paid : p.P ≤ 5)
    (history : (Sys.init deployment).initialHistory (env 11) 11 registration.request.datum =
      some origin.inception)
    (facts : BookedFacts p CardanoKeri.Registry.Examples.p registration 1 42 5) :
    RegistrationEvent p env (Sys.init deployment) registered :=
  ⟨11, 1, 42, 5, { dregIn := p.D, bIn := p.B, poolIn := 5 }, .checkpointLive live,
    CardanoKeri.Registry.Examples.p, CardanoKeri.Registry.Examples.env,
    CardanoKeri.Registry.Examples.cfg, registrationReceipt, registration, origin,
    rfl, rfl, Step.register 1 42 5 paid, delivered_origin, ⟨facts, history⟩, rfl⟩

theorem keepPath (env : SystemEnv)
    (history : (Sys.init deployment).initialHistory (env 11) 11 registration.request.datum =
      some origin.inception) :
    CarrierHistory Checkpoint.Examples.p env (releaseTerms i rp Checkpoint.Examples.p) active 11
      startEdges registered foldWorld carrier :=
  registeredPath _ _ (registrationEvent _ _ (by decide) history (by decide))

theorem drainLedger : ValidLedger foldWorld (after foldWorld drainObs) drainObs 0 := by ledger
theorem freezeLedger :
    ValidLedger (after foldWorld drainObs) (after (after foldWorld drainObs) freezeObs) freezeObs 0 := by
  ledger
theorem topUpLedger : ValidLedger foldWorld (after foldWorld topUpObs) topUpObs 0 := by ledger

theorem drainReach : Reach (after foldWorld drainObs) :=
  reachNeutral foldReach drainObs 0 drainLedger (by decide) (by decide) (by decide)

theorem drainedPath (env : SystemEnv)
    (history : (Sys.init deployment).initialHistory (env 11) 11 registration.request.datum =
      some origin.inception)
    (read : (env 11).rotationTo 0 0 1 = true)
    (correspondence : AdvanceCorrespondence (env 11) (.rotate 1 .keep 6) (.checkpointLive live) carrier drainObs
      drained.reference.index)
    (writer : registered.localWriter (env 11) 11 (.rotate 1 .keep 6) =
      some (some (.rotation origin.inception (Duplicity.writerFixture 11 1 .rotation)))) :
    CarrierHistory p5 env (releaseTerms i rp p5) active 11 drainedEdges drainedSys
      (after foldWorld drainObs) drained := by
  refine .spend (registeredPath _ _ (registrationEvent _ _ (by decide) history (by decide)))
    ⟨103, drainObs, 0, drainLedger⟩ (action := .rotate 1 .keep 6) (now := 3) (flow := drainFlow)
    (state := .checkpointLive { live with sn := 1, epoch := 1, pool := 0 })
    ⟨rfl, ⟨⟨rfl, rfl⟩, correspondence, fun _ h => by cases h⟩, ⟨rfl, rfl⟩, (fun _ _ h => by cases h),
      Step.rotateKeepPaid 3 1 6 read (by decide) (by decide), rfl, by rw [writer]; rfl, ?_,
      flowPaid_of_payments (by signer_decide), (fun _ => ⟨_, rfl⟩), (fun _ => rfl),
      (fun _ _ => by decide), (fun _ => ⟨origin, rfl, by decide⟩), (fun _ => by decide),
      (fun _ _ h => by cases h), (fun _ h => by cases h), (fun _ h => by cases h)⟩
  rw [writer]
  rfl

theorem rotatedPath (env : SystemEnv)
    (history : (Sys.init deployment).initialHistory (env 11) 11 registration.request.datum =
      some origin.inception)
    (read : (env 11).rotationTo 0 0 1 = true)
    (correspondence : AdvanceCorrespondence (env 11) (.rotate 1 .keep 6) (.checkpointLive live) carrier advanceObs
      advanced.reference.index)
    (writer : registered.localWriter (env 11) 11 (.rotate 1 .keep 6) =
      some (some (.rotation origin.inception (Duplicity.writerFixture 11 1 .rotation)))) :
    CarrierHistory Checkpoint.Examples.p env (releaseTerms i rp Checkpoint.Examples.p) active 11
      rotationEdges rotated advancedWorld advanced := by
  refine .spend (keepPath env history) ⟨103, advanceObs, 0, advanceLedger⟩
    (action := .rotate 1 .keep 6) (now := 3) (flow := rotatedFlow) (state := .checkpointLive rotatedLive)
    ⟨rfl, ⟨⟨rfl, rfl⟩, correspondence, fun _ h => by cases h⟩, ⟨rfl, rfl⟩, (fun _ _ h => by cases h),
      Step.rotateKeepPaid 3 1 6 read (by decide) (by decide), rfl, by rw [writer]; rfl, ?_,
      flowPaid_of_payments (by signer_decide), (fun _ => ⟨_, rfl⟩), (fun _ => rfl),
      (fun _ _ => by decide), (fun _ => ⟨origin, rfl, by decide⟩), (fun _ => by decide),
      (fun _ _ h => by cases h), (fun _ h => by cases h), (fun _ h => by cases h)⟩
  rw [writer]
  rfl

theorem openedPath (env : SystemEnv)
    (path : CarrierHistory Checkpoint.Examples.p env (releaseTerms i rp Checkpoint.Examples.p)
      active 11 rotationEdges rotated advancedWorld advanced) :
    CarrierHistory Checkpoint.Examples.p env (releaseTerms i rp Checkpoint.Examples.p) active 11
      rotationEdges committed pledgeWorld advanced :=
  .retain path ⟨104, pledgeObs, 0, pledgeLedger⟩ (by decide)
    (.openCommitment ⟨commitment, rfl, by decide, rfl⟩) (by rfl)

/-! ## The spends -/

theorem keepSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger foldWorld w' obs 0)
    (tx : identity = 103)
    (input : namedInput obs carrier.reference = some carrier)
    (created : obs.outputs[0]? = some advanced)
    (correspondence : AdvanceCorrespondence (env 11) (.rotate 1 .keep 6) (.checkpointLive live) carrier obs
      advanced.reference.index)
    (read : (env 11).rotationTo 0 0 1 = true)
    (writer : (registered.localWriter (env 11) 11 (.rotate 1 .keep 6)).isSome = true)
    (noMint : SingularApplicationHeld.Assets.mintQty obs.assets active = 0)
    (paid : FlowPaid i obs.outputs carrier.reference rotatedFlow) :
    SpendAccepted i rp Checkpoint.Examples.p env active 11
      (⟨identity, obs, 0, ledger⟩ : Transaction _ _) registered
      carrier advanced (.rotate 1 .keep 6) 3 rotatedFlow (.checkpointLive rotatedLive) := by
  subst tx
  exact ⟨input, ⟨⟨created, rfl⟩, correspondence, fun _ h => by cases h⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h), Step.rotateKeepPaid 3 1 6 read (by decide) (by decide),
    rfl, writer, paid,
    (fun _ _ => by decide), (fun _ => ⟨origin, rfl, by decide⟩), (fun _ => ⟨_, rfl⟩), (fun _ => rfl),
    (fun _ => noMint), (fun _ _ h => by cases h), (fun _ h => by cases h), (fun _ h => by cases h)⟩

theorem depositSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger foldWorld w' obs 0)
    (tx : identity = 103)
    (input : namedInput obs carrier.reference = some carrier)
    (created : obs.outputs[0]? = some advanced)
    (correspondence : AdvanceCorrespondence (env 11) (.rotate 1 .deposit 6) (.checkpointLive live) carrier obs
      advanced.reference.index)
    (read : (env 11).rotationTo 0 0 1 = true)
    (authorized : (env 11).depositAuthorized 1 = true)
    (writer : (registered.localWriter (env 11) 11 (.rotate 1 .deposit 6)).isSome = true)
    (noMint : SingularApplicationHeld.Assets.mintQty obs.assets active = 0)
    (paid : FlowPaid i obs.outputs carrier.reference depositFlow) :
    SpendAccepted i rp Checkpoint.Examples.p env active 11
      (⟨identity, obs, 0, ledger⟩ : Transaction _ _) registered
      carrier advanced (.rotate 1 .deposit 6) 3 depositFlow (.checkpointLive rotatedLive) := by
  subst tx
  exact ⟨input, ⟨⟨created, rfl⟩, correspondence, fun _ h => by cases h⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h),
    Step.rotateDepositPaid 3 1 6 read (by decide) authorized (by decide), rfl, writer, paid,
    (fun _ _ => by decide), (fun _ => ⟨origin, rfl, by decide⟩), (fun _ => ⟨_, rfl⟩), (fun _ => rfl),
    (fun _ => noMint), (fun _ _ h => by cases h), (fun _ h => by cases h), (fun _ h => by cases h)⟩

theorem topUpSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger foldWorld w' obs 0)
    (tx : identity = 103)
    (input : namedInput obs carrier.reference = some carrier)
    (created : obs.outputs[0]? = some toppedUp)
    (noMint : SingularApplicationHeld.Assets.mintQty obs.assets active = 0)
    (spentAlone : Custody.scriptInputs obs carrier.credential = [carrier])
    (createdAlone : Custody.scriptOutputs obs carrier.credential = [toppedUp])
    (paid : FlowPaid i obs.outputs carrier.reference { poolIn := 2 }) :
    SpendAccepted i rp Checkpoint.Examples.p env active 11
      (⟨identity, obs, 0, ledger⟩ : Transaction _ _) registered
      carrier toppedUp (.topUp 2) 3 { poolIn := 2 } (.checkpointLive toppedUpLive) := by
  subst tx
  exact ⟨input, ⟨⟨created, rfl⟩, trivial, fun _ h => by cases h⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h), Step.topUp 3 2 rfl (by decide), rfl, rfl, paid,
    (fun _ h => absurd rfl (h 2)), (fun _ => ⟨origin, rfl, by decide⟩), (fun _ => ⟨_, rfl⟩),
    (fun _ => rfl), (fun _ => noMint), (fun _ _ h => by cases h), (fun _ _ => spentAlone),
    (fun _ _ => createdAlone)⟩

theorem freezeSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger (after foldWorld drainObs) w' obs 0)
    (tx : identity = 106)
    (input : namedInput obs drained.reference = some drained)
    (created : obs.outputs[0]? = some frozen)
    (correspondence : AdvanceCorrespondence (env 11) (.freeze 2 6)
      (drainedSys.states 11) drained obs
      frozen.reference.index)
    (read : (env 11).freezeTo 1 1 2 = true)
    (writer : (drainedSys.localWriter (env 11) 11 (.freeze 2 6)).isSome = true)
    (noMint : SingularApplicationHeld.Assets.mintQty obs.assets active = 0)
    (paid : FlowPaid i obs.outputs drained.reference freezeFlow) :
    SpendAccepted i rp p5 env active 11 (⟨identity, obs, 0, ledger⟩ : Transaction _ _) drainedSys
      drained frozen (.freeze 2 6) 4 freezeFlow (.checkpointLive frozenLive) := by
  subst tx
  exact ⟨input, ⟨⟨created, rfl⟩, correspondence, fun _ h => by cases h⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h), Step.freeze 4 2 6 read (by decide) (by decide) rfl rfl, rfl, writer, paid,
    (fun _ _ => by decide), (fun _ => ⟨origin, rfl, by decide⟩), (fun _ => ⟨_, rfl⟩), (fun _ => rfl),
    (fun _ => noMint), (fun _ _ h => by cases h), (fun _ h => by cases h), (fun _ h => by cases h)⟩

theorem convictSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger pledgeWorld w' obs 0)
    (tx : identity = 105)
    (input : namedInput obs advanced.reference = some advanced)
    (created : obs.outputs[0]? = some convicted)
    (presented : ((env 11).convictionSpend 1 1).map Registry.Conviction.output = some ⟨105, 0⟩)
    (corresponds : (env 11).convictionReads.corresponds advanced.reference convicted.reference
      advanced.credential obs.assets)
    (rival : (env 11).acceptsRival 1 1 = true)
    (entitled : commitment.entitles (env 11) rotatedLive 7 5)
    (writer : (committed.localWriter (env 11) 11 (.convict 7 commitment)).isSome = true)
    (noMint : SingularApplicationHeld.Assets.mintQty obs.assets active = 0)
    (soleHolder : Custody.tokenHolders obs active = [convicted])
    (paid : FlowPaid i obs.outputs advanced.reference convictFlow) :
    SpendAccepted i rp Checkpoint.Examples.p env active 11
      (⟨identity, obs, 0, ledger⟩ : Transaction _ _) committed
      advanced convicted (.convict 7 commitment) 5 convictFlow
      (.checkpointConvicted rotatedLive.hash) := by
  subst tx
  refine ⟨input, ⟨⟨created, rfl⟩, trivial, fun key h => ?_⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h), Step.convict 5 7 commitment rival entitled, by unfold Sys.revealOpen; decide, writer, paid,
    (fun _ _ => by decide), (fun _ => ⟨origin, rfl, by decide⟩), (fun _ => ⟨_, rfl⟩), (fun _ => rfl),
    (fun _ => noMint), (fun _ _ _ => soleHolder), (fun _ h => by cases h), (fun _ h => by cases h)⟩
  cases h
  exact ⟨presented, corresponds⟩

/-! ## The two assemblies -/

/-- An output at the application address is not the successor and, for a payer elsewhere, not the
payer's; the statement fails unless the flow pays what that output reads as. A bare output reads as
nothing (`reading = none`), so no flow pays it; an output naming the checkpoint reads as an address
and an amount, which the flow must pay. -/
theorem stray_unaccounted {rp' : CardanoKeri.Registry.Params} {p : Checkpoint.Params} {flow : Flow}
    {old : ObservedOutput} {state : Checkpoint.State} {o : Observation} {stray : ObservedOutput}
    (member : stray ∈ o.outputs)
    (reading : Option (Nat × Nat))
    (read : paymentOf (releaseTerms i rp' p) old.reference stray = reading)
    (elsewhere : stray.address ≠ old.address) (unpaid : ∀ q ∈ flowPayments flow, reading ≠ some q)
    (other : Address) (notHere : returnsTo other stray = false) :
    ¬ CheckpointNothingButPayments (releaseTerms i rp' p) release active 11 other old flow state o := by
  intro holds
  have listed : reading ∈
      (o.outputs.filter fun x => !returnsTo other x &&
        !successor (releaseTerms i rp' p) release active 11 old state x).map
        (paymentOf (releaseTerms i rp' p) old.reference) := by
    refine List.mem_map.mpr ⟨stray, List.mem_filter.mpr ⟨member, ?_⟩, read⟩
    have : successor (releaseTerms i rp' p) release active 11 old state stray = false := by
      simp only [successor, beq_eq_false_iff_ne.mpr elsewhere, Bool.false_and]
    simp [notHere, this]
  have survives : ∀ (paid : List (Nat × Nat)) (rest : List (Option (Nat × Nat))),
      (∀ q ∈ paid, reading ≠ some q) → reading ∈ rest →
      reading ∈ paid.foldl (fun rest q => rest.erase (some q)) rest := by
    intro paid
    induction paid with
    | nil => intro rest _ there; exact there
    | cons q paid ih =>
      intro rest fresh there
      refine ih _ (fun q' h => fresh q' (List.mem_cons_of_mem _ h))
        ((List.mem_erase_of_ne ?_).mpr there)
      intro same
      exact fresh q (List.mem_cons_self ..) same
  have := survives (flowPayments flow) _ unpaid listed
  have empty := holds.2.1
  unfold unaccounted unaccountedBy at empty
  rw [empty] at this
  exact absurd this (by simp)

theorem stray_elsewhere (tx index : Nat) (other : Address)
    (elsewhere : other.paymentCredential ≠ release.applicationCredential) :
    returnsTo other (strayOutput tx index) = false := by
  unfold returnsTo strayOutput
  refine beq_eq_false_iff_ne.mpr fun same => elsewhere ?_
  rw [← same]
  rfl

/-- A bare output reads as no payment of any checkpoint. -/
theorem stray_is_unread (rp' : CardanoKeri.Registry.Params) (p : Checkpoint.Params)
    (ref : OutRef) (tx index : Nat) :
    paymentOf (releaseTerms i rp' p) ref (strayOutput tx index) = none := by
  unfold paymentOf paymentNaming strayOutput Interpretation.repays
  simp

/-- Builds one checkpoint payment row from an accepted honest spend and its diversion. -/
theorem payment_row (W : CheckpointWitness) {tx index : Nat}
    (journey : Journey W.p)
    (path : CarrierHistory W.p W.env (releaseTerms i W.rp W.p) active 11 W.edges W.s W.w W.old)
    (past : Reach W.w)
    (ledger : ValidLedger W.w (after W.w W.obs) W.obs W.fee)
    (ledger' : ValidLedger W.w (after W.w (diverted.apply W.obs)) (diverted.apply W.obs) W.fee)
    (mint : policyDelta W.obs.assets release.statePolicy [] = true)
    (noState : ∀ input ∈ W.obs.inputs, input.credential ≠ release.statePolicy)
    (untouched : ∀ r ∈ W.w.registries, r.state.reference ∉ W.obs.assets.spent)
    (mint' : policyDelta (diverted.apply W.obs).assets release.statePolicy [] = true)
    (noState' : ∀ input ∈ (diverted.apply W.obs).inputs, input.credential ≠ release.statePolicy)
    (untouched' : ∀ r ∈ W.w.registries, r.state.reference ∉ (diverted.apply W.obs).assets.spent)
    (honest : WitnessSpends W W.env (⟨W.identity, W.obs, W.fee, ledger⟩ : Transaction _ _))
    (altered : WitnessSpends W W.env
      (⟨W.identity, diverted.apply W.obs, W.fee, ledger'⟩ : Transaction _ _))
    (holds : CheckpointNothingButPayments (releaseTerms i W.rp W.p) release active 11 W.payer
      W.old W.flow W.state W.obs)
    (scripts : OnlyDeploymentScripts runScripts runScript W.obs)
    (member : strayOutput tx index ∈ (diverted.apply W.obs).outputs)
    (checkpoint : (strayOutput tx index).address ≠ W.old.address)
    (unpaid : ∀ q ∈ flowPayments W.flow, (none : Option (Nat × Nat)) ≠ some q) :
    CheckpointPaymentRefused W := by
  refine ⟨⟨journey, path, past⟩, _, _, ⟨W.identity, W.obs, W.fee, ledger⟩,
    ⟨W.identity, diverted.apply W.obs, W.fee, ledger'⟩, ⟨rfl, rfl, rfl⟩, ⟨rfl, rfl, rfl⟩,
    reachNeutral past W.obs W.fee ledger mint noState untouched,
    reachNeutral past _ W.fee ledger' mint' noState' untouched', ⟨honest, holds, scripts⟩,
    altered, fun other elsewhere d script accepted => ?_⟩
  exact stray_unaccounted member none (stray_is_unread _ _ _ _ _) checkpoint unpaid other
    (stray_elsewhere _ _ _ elsewhere) accepted.2.1

theorem script_row (W : CheckpointWitness) (edit : Edit) (altEnv : SystemEnv)
    (journey : Journey W.p)
    (path : CarrierHistory W.p W.env (releaseTerms i W.rp W.p) active 11 W.edges W.s W.w W.old)
    (altPath : CarrierHistory W.p altEnv (releaseTerms i W.rp W.p) active 11 W.edges W.s W.w W.old)
    (past : Reach W.w)
    (ledger : ValidLedger W.w (after W.w W.obs) W.obs W.fee)
    (ledger' : ValidLedger W.w (after W.w (edit.apply W.obs)) (edit.apply W.obs) W.fee)
    (mint : policyDelta (edit.apply W.obs).assets release.statePolicy [] = true)
    (noState : ∀ input ∈ (edit.apply W.obs).inputs, input.credential ≠ release.statePolicy)
    (untouched : ∀ r ∈ W.w.registries, r.state.reference ∉ (edit.apply W.obs).assets.spent)
    (honest : WitnessSpends W W.env (⟨W.identity, W.obs, W.fee, ledger⟩ : Transaction _ _))
    (altered : WitnessSpends W altEnv
      (⟨W.identity, edit.apply W.obs, W.fee, ledger'⟩ : Transaction _ _))
    (holds : CheckpointNothingButPayments (releaseTerms i W.rp W.p) release active 11 W.payer
      W.old W.flow W.state W.obs)
    (scripts : OnlyDeploymentScripts runScripts runScript W.obs)
    (violates : ∀ (d : Scripts) (script : Nat → Bool), Excludes d → script 901 = true →
      ¬ OnlyDeploymentScripts d script (edit.apply W.obs)) :
    CheckpointScriptRefused W edit altEnv :=
  ⟨⟨journey, path, past⟩, altPath, _, _, ⟨W.identity, edit.apply W.obs, W.fee, ledger'⟩,
    ⟨W.identity, W.obs, W.fee, ledger⟩, ⟨rfl, rfl, rfl⟩, ⟨rfl, rfl, rfl⟩,
    reachNeutral past _ W.fee ledger' mint noState untouched, altered, ⟨honest, holds, scripts⟩,
    fun d script excluded isScript _ accepted => violates d script excluded isScript accepted.2.2⟩

/-! ## The rows -/

/-! ### Rotation keeping the bond -/

theorem rotateKeep_diverted_refused : CheckpointPaymentRefused keepWitness :=
  payment_row keepWitness (tx := 103) (index := 3) journey_run (keepPath Examples.env (by signer_decide))
    foldReach advanceLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)
    (by signer_decide) (by signer_decide)
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)

theorem rotateKeep_foreignMint_refused :
    CheckpointScriptRefused keepWitness foreignMint keepWitness.mintEnv :=
  script_row keepWitness foreignMint keepWitness.mintEnv journey_run
    (keepPath Examples.env (by signer_decide))
    (keepPath (readsMint .advance [(alien, 1)] Examples.env) (by signer_decide)) foldReach
    advanceLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem rotateKeep_foreignSpend_refused :
    CheckpointScriptRefused keepWitness foreignSpend keepWitness.env :=
  script_row keepWitness foreignSpend keepWitness.env journey_run
    (keepPath Examples.env (by signer_decide)) (keepPath Examples.env (by signer_decide)) foldReach
    advanceLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem rotateKeep_foreignRun_refused :
    CheckpointScriptRefused keepWitness foreignRun keepWitness.env :=
  script_row keepWitness foreignRun keepWitness.env journey_run
    (keepPath Examples.env (by signer_decide)) (keepPath Examples.env (by signer_decide)) foldReach
    advanceLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ### Rotation depositing the bond -/

theorem rotateDeposit_diverted_refused : CheckpointPaymentRefused depositWitness :=
  payment_row depositWitness (tx := 103) (index := 3) journey_run
    (keepPath (depositing Examples.env) (by signer_decide)) foldReach advanceLedger (by ledger)
    (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)

theorem rotateDeposit_foreignMint_refused :
    CheckpointScriptRefused depositWitness foreignMint depositWitness.mintEnv :=
  script_row depositWitness foreignMint depositWitness.mintEnv journey_run
    (keepPath (depositing Examples.env) (by signer_decide))
    (keepPath (depositing (readsMint .advance [(alien, 1)] Examples.env)) (by signer_decide)) foldReach
    advanceLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem rotateDeposit_foreignSpend_refused :
    CheckpointScriptRefused depositWitness foreignSpend depositWitness.env :=
  script_row depositWitness foreignSpend depositWitness.env journey_run
    (keepPath (depositing Examples.env) (by signer_decide)) (keepPath (depositing Examples.env) (by signer_decide))
    foldReach advanceLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem rotateDeposit_foreignRun_refused :
    CheckpointScriptRefused depositWitness foreignRun depositWitness.env :=
  script_row depositWitness foreignRun depositWitness.env journey_run
    (keepPath (depositing Examples.env) (by signer_decide)) (keepPath (depositing Examples.env) (by signer_decide))
    foldReach advanceLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ### Top up -/

theorem topUp_diverted_refused : CheckpointPaymentRefused topUpWitness :=
  payment_row topUpWitness (tx := 103) (index := 2) journey_run (keepPath Examples.env (by signer_decide))
    foldReach topUpLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)
    (by signer_decide) (by signer_decide) (topUpSpend _ _ rfl rfl rfl (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide))) (topUpSpend _ _ rfl rfl rfl (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)

theorem topUp_foreignMint_refused :
    CheckpointScriptRefused topUpWitness foreignMint topUpWitness.mintEnv :=
  script_row topUpWitness foreignMint topUpWitness.mintEnv journey_run
    (keepPath Examples.env (by signer_decide)) (keepPath Examples.env (by signer_decide)) foldReach
    topUpLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (topUpSpend _ _ rfl rfl rfl (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide))) (topUpSpend _ _ rfl rfl rfl (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem topUp_foreignSpend_refused :
    CheckpointScriptRefused topUpWitness foreignSpend topUpWitness.env :=
  script_row topUpWitness foreignSpend topUpWitness.env journey_run
    (keepPath Examples.env (by signer_decide)) (keepPath Examples.env (by signer_decide)) foldReach
    topUpLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (topUpSpend _ _ rfl rfl rfl (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide))) (topUpSpend _ _ rfl rfl rfl (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem topUp_foreignRun_refused :
    CheckpointScriptRefused topUpWitness foreignRun topUpWitness.env :=
  script_row topUpWitness foreignRun topUpWitness.env journey_run
    (keepPath Examples.env (by signer_decide)) (keepPath Examples.env (by signer_decide)) foldReach
    topUpLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (topUpSpend _ _ rfl rfl rfl (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide))) (topUpSpend _ _ rfl rfl rfl (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ### Freeze -/

theorem freeze_diverted_refused : CheckpointPaymentRefused freezeWitness :=
  payment_row freezeWitness (tx := 106) (index := 3) journey_drain
    (drainedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl)
    drainReach freezeLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)
    (by signer_decide) (by signer_decide)
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)

theorem freeze_foreignMint_refused :
    CheckpointScriptRefused freezeWitness foreignMint freezeWitness.mintEnv :=
  script_row freezeWitness foreignMint freezeWitness.mintEnv journey_drain
    (drainedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl)
    (drainedPath (readsMint .freeze [(alien, 1)] Examples.env) (by signer_decide) (by signer_decide)
      ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl)
    drainReach freezeLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem freeze_foreignSpend_refused :
    CheckpointScriptRefused freezeWitness foreignSpend freezeWitness.env :=
  script_row freezeWitness foreignSpend freezeWitness.env journey_drain
    (drainedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl)
    (drainedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl)
    drainReach freezeLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem freeze_foreignRun_refused :
    CheckpointScriptRefused freezeWitness foreignRun freezeWitness.env :=
  script_row freezeWitness foreignRun freezeWitness.env journey_drain
    (drainedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl)
    (drainedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl)
    drainReach freezeLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ### Conviction -/

theorem convict_diverted_refused : CheckpointPaymentRefused convictWitness :=
  payment_row convictWitness (tx := 105) (index := 4) journey_run
    (openedPath Examples.env
      (rotatedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl))
    pledgeReach convictionLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)
    (by signer_decide) (by signer_decide)
    (convictSpend _ _ rfl rfl rfl (by signer_decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
      (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (convictSpend _ _ rfl rfl rfl (by signer_decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
      (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)

theorem convict_foreignMint_refused :
    CheckpointScriptRefused convictWitness foreignMint convictWitness.mintEnv :=
  script_row convictWitness foreignMint convictWitness.mintEnv journey_run
    (openedPath Examples.env
      (rotatedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl))
    (openedPath (convictionReadsMint [(alien, 1)] Examples.env)
      (rotatedPath _ (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl))
    pledgeReach convictionLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (convictSpend _ _ rfl rfl rfl (by signer_decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
      (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (convictSpend _ _ rfl rfl rfl (by signer_decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
      (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem convict_foreignSpend_refused :
    CheckpointScriptRefused convictWitness foreignSpend convictWitness.env :=
  script_row convictWitness foreignSpend convictWitness.env journey_run
    (openedPath Examples.env
      (rotatedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl))
    (openedPath Examples.env
      (rotatedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl))
    pledgeReach convictionLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (convictSpend _ _ rfl rfl rfl (by signer_decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
      (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (convictSpend _ _ rfl rfl rfl (by signer_decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
      (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem convict_foreignRun_refused :
    CheckpointScriptRefused convictWitness foreignRun convictWitness.env :=
  script_row convictWitness foreignRun convictWitness.env journey_run
    (openedPath Examples.env
      (rotatedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl))
    (openedPath Examples.env
      (rotatedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl))
    pledgeReach convictionLedger (by ledger) (by signer_decide) (by signer_decide) (by signer_decide)
    (convictSpend _ _ rfl rfl rfl (by signer_decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
      (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (convictSpend _ _ rfl rfl rfl (by signer_decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
      (by signer_decide) (by signer_decide) (by signer_decide) (flowPaid_of_payments (by signer_decide)))
    (by signer_decide) (by signer_decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ### Register -/

theorem registeredPathOf (f : FoldObservation) (o : Observation)
    (ledger : ValidLedger requestWorld (foldAfter requestWorld f) o 0)
    (created : o.outputs[1]? = some carrier) :
    CarrierHistory Checkpoint.Examples.p Examples.env (releaseTerms i rp Checkpoint.Examples.p)
      active 11 startEdges registered (foldAfter requestWorld f) carrier :=
  .register (.init Examples.deployment)
    (registrationEvent _ _ (by signer_decide) (by signer_decide) (by signer_decide)) rfl (origin := origin) rfl
    (live := live) rfl ⟨102, o, 0, ledger⟩ rfl ⟨created, rfl⟩ ⟨rfl, rfl⟩

theorem register_diverted_refused : RegisterRefused PaymentsRefused diverted :=
  ⟨journey_run, reachFold requestReach _ 4 (by ledger) List.mem_cons_self (by signer_decide) rfl,
    by signer_decide, by signer_decide,
    registeredPathOf (diverted.applyFold foldObs) (diverted.apply foldedObs) (by ledger) rfl,
    stray_refused (tx := 102) (index := 3) rfl (by signer_decide) (by signer_decide)⟩

theorem register_foreignMint_refused : RegisterRefused ScriptsRefused foreignMint :=
  ⟨journey_run, reachFold requestReach _ 4 (by ledger) List.mem_cons_self (by signer_decide) rfl,
    by signer_decide, by signer_decide,
    registeredPathOf (foreignMint.applyFold foldObs) (foreignMint.apply foldedObs) (by ledger) rfl,
    scripts_refused_of fun d script ex _ => foreignMint_violates _ d script ex⟩

theorem register_foreignSpend_refused : RegisterRefused ScriptsRefused foreignSpend :=
  ⟨journey_run, reachFold requestReach _ 4 (by ledger) List.mem_cons_self (by signer_decide) rfl,
    by signer_decide, by signer_decide,
    registeredPathOf (foreignSpend.applyFold foldObs) (foreignSpend.apply foldedObs) (by ledger) rfl,
    scripts_refused_of fun d script ex isScript => foreignSpend_violates _ d script ex isScript⟩

theorem register_foreignRun_refused : RegisterRefused ScriptsRefused foreignRun :=
  ⟨journey_run, reachFold requestReach _ 4 (by ledger) List.mem_cons_self (by signer_decide) rfl,
    by signer_decide, by signer_decide,
    registeredPathOf (foreignRun.applyFold foldObs) (foreignRun.apply foldedObs) (by ledger) rfl,
    scripts_refused_of fun d script ex _ => foreignRun_violates _ d script ex⟩

end CardanoKeri.Signer
