import CardanoKeri.Necessity.Payments
import CardanoKeri.Necessity.Scripts

/-! **Both statements at the checkpoint's steps.**

The checkpoint model (`Checkpoint.Step`) has a successor state and a money flow, no
transaction. The only relation between a checkpoint step and a ledger transaction is the
custody history's `CarrierHistory.spend`. `SpendAccepted` below is exactly the premises of
that constructor. It names the spent checkpoint, the successor output and, for rotation,
freeze and conviction, the whole mint field as the attestation read sees it. It constrains no
other output, no other input and no script run.

So each theorem here says what the model accepts, not what the deployed validators accept.

Commitment opening, reveal and sweep have no transaction of their own in the model
(`CarrierHistory.retain` takes any transaction that leaves the checkpoint unspent). -/

namespace CardanoKeri.Necessity

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody
open CardanoKeri.Checkpoint CardanoKeri.Checkpoint.Examples
open CardanoKeri.Registry.Examples (registration)
open CardanoKeri.Necessity.History

set_option maxRecDepth 20000
set_option maxHeartbeats 4000000

/-! ## The release terms

A checkpoint row is a journey of one release. `releaseTerms p` is the run's interpretation with
the checkpoint terms `p`, and `Journey p` says the run's genesis, booking and registration fold
are accepted at those terms. The registry release is the run's in every row. Freeze needs a
drained pool, so its rows run a release whose premium is the whole pool. -/

def releaseTerms (p : Checkpoint.Params) : Interpretation :=
  { i with economicsOf := fun _ => ⟨CardanoKeri.Registry.Examples.p, p⟩ }

def Journey (p : Checkpoint.Params) : Prop :=
  accepted (releaseTerms p) aenv rp p release openObs = true ∧
  accepted (releaseTerms p) aenv rp p release regObs = true ∧
  accepted (releaseTerms p) aenv rp p release foldedObs = true

/-! ## The model's acceptance of a checkpoint spend -/

/-- The premises of `CarrierHistory.spend`, for one transaction. -/
def SpendAccepted (p : Checkpoint.Params) (env : SystemEnv) (token : TokenId) (aid : AID)
    {w w' : CandidateWorld} (tx : Transaction w w') (s : Sys) (old out : ObservedOutput)
    (action : Checkpoint.Action) (now : Slot) (flow : Flow) (state : Checkpoint.State) : Prop :=
  namedInput tx.observation old.reference = some old ∧
  (tx.creates out ∧ AdvanceCorrespondence (env aid) action (s.states aid) old tx.observation ∧
    ∀ key, state = .terminationPending key →
      ((env aid).convictionSpend key.epoch key.sn).map Registry.Conviction.output = some out.reference ∧
      (env aid).convictionReads.corresponds old.reference out.reference old.credential
        tx.observation.assets) ∧
  Carries (releaseTerms p) token aid out state ∧
  (∀ refund pool, action ≠ .register refund pool) ∧
  Step p (env aid) action now (s.states aid) flow state ∧
  s.revealOpen aid action ∧
  (s.localWriter (env aid) aid action).isSome = true

/-- An accepted spend extends the carrier history: `SpendAccepted` asks for nothing less. -/
theorem SpendAccepted.extend {p env token aid w w' old out action now flow state} {s : Sys}
    {tx : Transaction w w'} {edges}
    (accepted_ : SpendAccepted p env token aid tx s old out action now flow state)
    (path : CarrierHistory p env (releaseTerms p) token aid edges s w old) :
    ∃ s', CarrierHistory p env (releaseTerms p) token aid ((s, s', out) :: edges) s' w' out := by
  obtain ⟨input, created, datum, ordinary, executed, opened, writer⟩ := accepted_
  exact ⟨_, .spend path tx input created datum ordinary executed opened writer rfl⟩

/-! ## The deployments the steps run in -/

def p5 : Checkpoint.Params := { D := 3, B := 2, P := 5, W := 5, hD := by decide, hB := by decide }

theorem journey_run : Journey p := by unfold Journey; decide

theorem journey_drain : Journey p5 := by unfold Journey; decide

/-- The attestation read of a transaction that also mints `extra`, for one advance kind. -/
def readsMint (kind : Attestation.Change) (extra : List (TokenId × Int)) (env : SystemEnv) :
    SystemEnv := fun aid =>
  { env aid with advanceReads := { (env aid).advanceReads with
      spend := fun k epoch sn next =>
        ((env aid).advanceReads.spend k epoch sn next).map fun read =>
          match k == kind with
          | true => { read with transaction :=
              { read.transaction with mint := read.transaction.mint ++ extra } }
          | false => read } }

/-- The conviction's read of a transaction that also mints `extra`. -/
def convictionReadsMint (extra : List (TokenId × Int)) (env : SystemEnv) : SystemEnv := fun aid =>
  { env aid with convictionReads := { (env aid).convictionReads with
      producingSpend := fun ref =>
        ((env aid).convictionReads.producingSpend ref).map fun read =>
          { read with transaction := { read.transaction with mint := read.transaction.mint ++ extra } } } }

/-- A controller who authorises the deposit of the next rotation. -/
def depositing (env : SystemEnv) : SystemEnv := fun aid =>
  { env aid with depositAuthorized := fun _ => true }

/-! ## The paths to each step -/

private abbrev start := [(Sys.init deployment, registered, carrier)]

theorem registeredPath (p : Checkpoint.Params) (env : SystemEnv)
    (event : RegistrationEvent p env (Sys.init deployment) registered) :
    CarrierHistory p env (releaseTerms p) active 11 start registered foldWorld carrier :=
  .register (.init deployment) event rfl (origin := origin) rfl (live := live) rfl
    ⟨102, foldedObs, 0, foldLedger⟩ rfl ⟨rfl, rfl⟩ ⟨rfl, rfl⟩

theorem registrationEvent (p : Checkpoint.Params) (env : SystemEnv)
    (paid : p.P ≤ 5)
    (history : (Sys.init deployment).initialHistory (env 11) 11 registration.request.datum =
      some origin.inception)
    (facts : BookedFacts p CardanoKeri.Registry.Examples.p registration 1 42 5) :
    RegistrationEvent p env (Sys.init deployment) registered :=
  ⟨11, 1, 42, 5, { dregIn := p.D, bIn := p.B, poolIn := 5 }, .present live,
    CardanoKeri.Registry.Examples.p, CardanoKeri.Registry.Examples.env,
    CardanoKeri.Registry.Examples.cfg, registrationReceipt, registration, origin,
    rfl, rfl, Step.register 1 42 5 paid, delivered_origin, ⟨facts, history⟩, rfl⟩

/-! ## The transactions -/

def depositObs := advanceObs
def freezeMint := freezeAsset

/-- The rotation when the premium is five: the whole pool goes to the relayer. -/
def drainOld : ObservedOutput := carrier
def drained : ObservedOutput := { advanced with lovelace := 9 }
def drainObs := observation [carrier, relayerFunds]
  [drained, cash 103 1 6 5, { cash 103 2 6 10 with assets := [(advanceAsset, 1)] }]
  [(advanceAsset, 1)] (invoked := [54])

def frozen : ObservedOutput := ⟨⟨106, 0⟩, 111, 7, .application 782, [(active, 1)], none⟩
def freezeObs := observation [drained, hunterFunds]
  [frozen, cash 106 1 6 2, { cash 106 2 6 10 with assets := [(freezeAsset, 1)] }]
  [(freezeAsset, 1)] (invoked := [54])

def toppedUp : ObservedOutput := ⟨⟨103, 0⟩, 111, 16, .application 780, [(active, 1)], none⟩
def topUpObs := observation [carrier, relayerFunds] [toppedUp, cash 103 1 6 8] []

def rotatedFlow : Flow := { hunter := some { addr := 6, pool := 1 } }
def depositFlow : Flow := { bIn := 0, hunter := some { addr := 6, pool := 1 } }
def drainFlow : Flow := { hunter := some { addr := 6, pool := 5 } }
def freezeFlow : Flow := { hunter := some { addr := 6, b := 2 } }
def toppedUpLive : Live := { live with pool := 7, toppedUp := true }
def frozenLive : Live := ⟨1, 1, false, true, 1, 42, 0, false⟩
def convictFlow : Flow :=
  { refund := some { addr := 42, b := 2, pool := 4 }, convictor := some { addr := 7, dreg := 3 } }

theorem drainLedger : ValidLedger foldWorld (after foldWorld drainObs) drainObs 0 := by ledger
theorem freezeLedger :
    ValidLedger (after foldWorld drainObs) (after (after foldWorld drainObs) freezeObs) freezeObs 0 := by
  ledger
theorem topUpLedger : ValidLedger foldWorld (after foldWorld topUpObs) topUpObs 0 := by ledger

theorem drainReach : Reach (after foldWorld drainObs) :=
  reachNeutral foldReach drainObs 0 drainLedger (by decide) (by decide) (by decide)

/-! ## The statements at one step -/

/-- At a reachable world with a reachable carrier history, the model accepts a checkpoint
spend that satisfies the statement, and the same spend with part of the payer's change left
at the application address, which violates it. -/
def CheckpointPaymentNeeded (kind : Checkpoint.Action → Prop) : Prop :=
  ∃ (p : Checkpoint.Params) (env : SystemEnv) (s : Sys) (edges : List (Sys × Sys × ObservedOutput))
    (w next next' : CandidateWorld) (old out : ObservedOutput) (action : Checkpoint.Action)
    (now : Slot) (flow : Flow) (state : Checkpoint.State)
    (honest : Transaction w next) (altered : Transaction w next')
    (payer : Address) (stray : ObservedOutput),
    kind action ∧ Journey p ∧ CarrierHistory p env (releaseTerms p) active 11 edges s w old ∧
    Reach w ∧ Reach next ∧ Reach next' ∧
    SpendAccepted p env active 11 honest s old out action now flow state ∧
    SpendAccepted p env active 11 altered s old out action now flow state ∧
    CheckpointNothingButPayments (releaseTerms p) active 11 payer old flow state honest.observation ∧
    altered.observation.inputs = honest.observation.inputs ∧
    (∃ funding ∈ altered.observation.inputs, funding.address = payer) ∧
    stray ∈ altered.observation.outputs ∧ stray ∈ next'.unspent ∧ stray.address ≠ payer ∧
    plain stray = true ∧ 0 < stray.lovelace ∧
    (∀ other : Address, other.paymentCredential ≠ release.applicationCredential →
      ¬ CheckpointNothingButPayments (releaseTerms p) active 11 other old flow state altered.observation)

/-- The same for the scripts: a foreign addition the model accepts, violating the statement
for every deployment without the foreign script. -/
def CheckpointScriptNeeded (kind : Checkpoint.Action → Prop) (edit : Edit) : Prop :=
  ∃ (p : Checkpoint.Params) (env : SystemEnv) (s : Sys) (edges : List (Sys × Sys × ObservedOutput))
    (w next : CandidateWorld) (old out : ObservedOutput) (action : Checkpoint.Action)
    (now : Slot) (flow : Flow) (state : Checkpoint.State) (altered : Transaction w next),
    kind action ∧ Journey p ∧ CarrierHistory p env (releaseTerms p) active 11 edges s w old ∧
    Reach w ∧ Reach next ∧
    SpendAccepted p env active 11 altered s old out action now flow state ∧
    (∃ honest : Observation, altered.observation = edit.apply honest ∧
      OnlyDeploymentScripts runScripts runScript honest) ∧
    (∀ (d : Scripts) (script : Nat → Bool), Excludes d → script 901 = true →
      ¬ OnlyDeploymentScripts d script altered.observation)

/-- A bare output at the application address is not the successor and, for a payer elsewhere,
not the payer's; the statement fails unless the flow pays that address that amount. -/
private theorem stray_unaccounted {p : Checkpoint.Params} {flow : Flow} {old : ObservedOutput} {state : Checkpoint.State}
    {o : Observation} {stray : ObservedOutput} (member : stray ∈ o.outputs)
    (bare : paymentOf (releaseTerms p) stray = some (71, 3))
    (elsewhere : stray.address ≠ old.address) (unpaid : (71, 3) ∉ flowPayments flow)
    (other : Address) (notHere : returnsTo other stray = false) :
    ¬ CheckpointNothingButPayments (releaseTerms p) active 11 other old flow state o := by
  intro holds
  have listed : some (71, 3) ∈
      (o.outputs.filter fun x => !returnsTo other x && !successor (releaseTerms p) active 11 old state x).map (paymentOf (releaseTerms p)) := by
    refine List.mem_map.mpr ⟨stray, List.mem_filter.mpr ⟨member, ?_⟩, bare⟩
    have : successor (releaseTerms p) active 11 old state stray = false := by
      simp only [successor, beq_eq_false_iff_ne.mpr elsewhere, Bool.false_and]
    simp [notHere, this]
  have survives : ∀ (paid : List (Nat × Nat)) (rest : List (Option (Nat × Nat))),
      (71, 3) ∉ paid → some (71, 3) ∈ rest →
      some (71, 3) ∈ paid.foldl (fun rest q => rest.erase (some q)) rest := by
    intro paid
    induction paid with
    | nil => intro rest _ there; exact there
    | cons q paid ih =>
      intro rest fresh there
      rw [List.mem_cons, not_or] at fresh
      refine ih _ fresh.2 ((List.mem_erase_of_ne ?_).mpr there)
      intro same
      exact fresh.1 (Option.some.inj same)
  have := survives (flowPayments flow) _ unpaid listed
  have empty := holds.2
  unfold unaccounted at empty
  rw [empty] at this
  exact absurd this (by simp)

private def stray (tx index : Nat) : ObservedOutput := ⟨⟨tx, index⟩, 71, 3, .empty, [], none⟩

private theorem stray_elsewhere (tx index : Nat) (other : Address)
    (elsewhere : other.paymentCredential ≠ release.applicationCredential) :
    returnsTo other (stray tx index) = false := by
  unfold returnsTo stray
  refine beq_eq_false_iff_ne.mpr fun same => elsewhere ?_
  rw [← same]
  rfl

/-- Builds one checkpoint payment witness from an accepted honest spend and its diversion. -/
private theorem paymentWitness {kind : Checkpoint.Action → Prop} {p env s edges w old out action now
    flow state} {identity tx index : Nat} {obs : Observation} {payer : Address}
    (isKind : kind action) (journey : Journey p)
    (path : CarrierHistory p env (releaseTerms p) active 11 edges s w old)
    (past : Reach w)
    (ledger : ValidLedger w (after w obs) obs 0)
    (ledger' : ValidLedger w (after w (diverted.apply obs)) (diverted.apply obs) 0)
    (mint : policyDelta obs.assets release.statePolicy [] = true)
    (noState : ∀ input ∈ obs.inputs, input.credential ≠ release.statePolicy)
    (untouched : ∀ r ∈ w.registries, r.state.reference ∉ obs.assets.spent)
    (mint' : policyDelta (diverted.apply obs).assets release.statePolicy [] = true)
    (noState' : ∀ input ∈ (diverted.apply obs).inputs, input.credential ≠ release.statePolicy)
    (untouched' : ∀ r ∈ w.registries, r.state.reference ∉ (diverted.apply obs).assets.spent)
    (honest : SpendAccepted p env active 11 (⟨identity, obs, 0, ledger⟩ : Transaction _ _)
      s old out action now flow state)
    (altered : SpendAccepted p env active 11 (⟨identity, diverted.apply obs, 0, ledger'⟩ : Transaction _ _)
      s old out action now flow state)
    (holds : CheckpointNothingButPayments (releaseTerms p) active 11 payer old flow state obs)
    (funded : ∃ funding ∈ (diverted.apply obs).inputs, funding.address = payer)
    (member : stray tx index ∈ (diverted.apply obs).outputs)
    (notPayer : (stray tx index).address ≠ payer)
    (checkpoint : (stray tx index).address ≠ old.address)
    (unpaid : (71, 3) ∉ flowPayments flow) :
    CheckpointPaymentNeeded kind := by
  refine ⟨p, env, s, edges, w, _, _, old, out, action, now, flow, state,
    ⟨identity, obs, 0, ledger⟩, ⟨identity, diverted.apply obs, 0, ledger'⟩, payer, stray tx index,
    isKind, journey, path, past, reachNeutral past obs 0 ledger mint noState untouched,
    reachNeutral past _ 0 ledger' mint' noState' untouched', honest, altered, holds, rfl, funded,
    member, ?_, notPayer, rfl, (by show 0 < 3; decide), fun other elsewhere => ?_⟩
  · exact List.mem_append_right _ member
  · exact stray_unaccounted member rfl checkpoint unpaid other (stray_elsewhere _ _ _ elsewhere)

private theorem scriptWitness {kind : Checkpoint.Action → Prop} {edit : Edit} {p env s edges w old out
    action now flow state} {identity : Nat} {obs : Observation}
    (isKind : kind action) (journey : Journey p)
    (path : CarrierHistory p env (releaseTerms p) active 11 edges s w old)
    (past : Reach w)
    (ledger : ValidLedger w (after w (edit.apply obs)) (edit.apply obs) 0)
    (mint : policyDelta (edit.apply obs).assets release.statePolicy [] = true)
    (noState : ∀ input ∈ (edit.apply obs).inputs, input.credential ≠ release.statePolicy)
    (untouched : ∀ r ∈ w.registries, r.state.reference ∉ (edit.apply obs).assets.spent)
    (altered : SpendAccepted p env active 11 (⟨identity, edit.apply obs, 0, ledger⟩ : Transaction _ _)
      s old out action now flow state)
    (holds : OnlyDeploymentScripts runScripts runScript obs)
    (violates : ∀ (d : Scripts) (script : Nat → Bool), Excludes d → script 901 = true →
      ¬ OnlyDeploymentScripts d script (edit.apply obs)) :
    CheckpointScriptNeeded kind edit :=
  ⟨p, env, s, edges, w, _, old, out, action, now, flow, state, ⟨identity, edit.apply obs, 0, ledger⟩,
    isKind, journey, path, past, reachNeutral past _ 0 ledger mint noState untouched, altered, ⟨obs, rfl, holds⟩,
    violates⟩

/-! ## Rotation keeping the bond -/

def isKeep : Checkpoint.Action → Prop := fun a => ∃ sn payee, a = .rotate sn .keep payee

private theorem keepPath (env : SystemEnv)
    (history : (Sys.init deployment).initialHistory (env 11) 11 registration.request.datum =
      some origin.inception) :
    CarrierHistory p env (releaseTerms p) active 11 start registered foldWorld carrier :=
  registeredPath _ _ (registrationEvent _ _ (by decide) history (by decide))

/-- The premises of the run's rotation, in any environment whose advance read matches the
transaction's mint. -/
private theorem keepSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger foldWorld w' obs 0)
    (tx : identity = 103)
    (input : namedInput obs carrier.reference = some carrier)
    (created : obs.outputs[0]? = some advanced)
    (correspondence : AdvanceCorrespondence (env 11) (.rotate 1 .keep 6) (.present live) carrier obs)
    (read : (env 11).rotationTo 0 0 1 = true)
    (writer : (registered.localWriter (env 11) 11 (.rotate 1 .keep 6)).isSome = true) :
    SpendAccepted p env active 11 (⟨identity, obs, 0, ledger⟩ : Transaction _ _) registered
      carrier advanced (.rotate 1 .keep 6) 3 rotatedFlow (.present rotatedLive) := by
  subst tx
  exact ⟨input, ⟨⟨created, rfl⟩, correspondence, fun _ h => by cases h⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h), Step.rotateKeepPaid 3 1 6 read (by decide) (by decide),
    rfl, writer⟩

theorem rotateKeep_admits_diverted_payment : CheckpointPaymentNeeded isKeep :=
  paymentWitness (action := .rotate 1 .keep 6) (payer := ⟨6, none⟩) (tx := 103) (index := 3)
    ⟨1, 6, rfl⟩ journey_run (keepPath Examples.env (by decide)) foldReach advanceLedger (by ledger)
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)

theorem rotateKeep_admits_foreign_mint : CheckpointScriptNeeded isKeep foreignMint :=
  scriptWitness (action := .rotate 1 .keep 6) ⟨1, 6, rfl⟩ journey_run
    (keepPath (readsMint .advance [(alien, 1)] Examples.env) (by decide)) foldReach
    (obs := advanceObs) (identity := 103) (by ledger) (by decide) (by decide) (by decide)
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (by decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem rotateKeep_admits_foreign_spend : CheckpointScriptNeeded isKeep foreignSpend :=
  scriptWitness (action := .rotate 1 .keep 6) ⟨1, 6, rfl⟩ journey_run (keepPath Examples.env (by decide))
    foldReach (obs := advanceObs) (identity := 103) (by ledger) (by decide) (by decide) (by decide)
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (by decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem rotateKeep_admits_foreign_run : CheckpointScriptNeeded isKeep foreignRun :=
  scriptWitness (action := .rotate 1 .keep 6) ⟨1, 6, rfl⟩ journey_run (keepPath Examples.env (by decide))
    foldReach (obs := advanceObs) (identity := 103) (by ledger) (by decide) (by decide) (by decide)
    (keepSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (by decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ## Rotation depositing the bond -/

def isDeposit : Checkpoint.Action → Prop := fun a => ∃ sn payee, a = .rotate sn .deposit payee

private theorem depositSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger foldWorld w' obs 0)
    (tx : identity = 103)
    (input : namedInput obs carrier.reference = some carrier)
    (created : obs.outputs[0]? = some advanced)
    (correspondence : AdvanceCorrespondence (env 11) (.rotate 1 .deposit 6) (.present live) carrier obs)
    (read : (env 11).rotationTo 0 0 1 = true)
    (authorized : (env 11).depositAuthorized 1 = true)
    (writer : (registered.localWriter (env 11) 11 (.rotate 1 .deposit 6)).isSome = true) :
    SpendAccepted p env active 11 (⟨identity, obs, 0, ledger⟩ : Transaction _ _) registered
      carrier advanced (.rotate 1 .deposit 6) 3 depositFlow (.present rotatedLive) := by
  subst tx
  exact ⟨input, ⟨⟨created, rfl⟩, correspondence, fun _ h => by cases h⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h),
    Step.rotateDepositPaid 3 1 6 read (by decide) authorized (by decide), rfl, writer⟩

theorem rotateDeposit_admits_diverted_payment : CheckpointPaymentNeeded isDeposit :=
  paymentWitness (action := .rotate 1 .deposit 6) (payer := ⟨6, none⟩) (tx := 103) (index := 3)
    ⟨1, 6, rfl⟩ journey_run (keepPath (depositing Examples.env) (by decide)) foldReach advanceLedger (by ledger)
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide) (by decide))
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide) (by decide))
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)

theorem rotateDeposit_admits_foreign_mint : CheckpointScriptNeeded isDeposit foreignMint :=
  scriptWitness (action := .rotate 1 .deposit 6) ⟨1, 6, rfl⟩ journey_run
    (keepPath (depositing (readsMint .advance [(alien, 1)] Examples.env)) (by decide)) foldReach
    (obs := advanceObs) (identity := 103) (by ledger) (by decide) (by decide) (by decide)
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide) (by decide))
    (by decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem rotateDeposit_admits_foreign_spend : CheckpointScriptNeeded isDeposit foreignSpend :=
  scriptWitness (action := .rotate 1 .deposit 6) ⟨1, 6, rfl⟩ journey_run
    (keepPath (depositing Examples.env) (by decide)) foldReach (obs := advanceObs) (identity := 103)
    (by ledger) (by decide) (by decide) (by decide)
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide) (by decide))
    (by decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem rotateDeposit_admits_foreign_run : CheckpointScriptNeeded isDeposit foreignRun :=
  scriptWitness (action := .rotate 1 .deposit 6) ⟨1, 6, rfl⟩ journey_run
    (keepPath (depositing Examples.env) (by decide)) foldReach (obs := advanceObs) (identity := 103)
    (by ledger) (by decide) (by decide) (by decide)
    (depositSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide) (by decide))
    (by decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ## Top up -/

def isTopUp : Checkpoint.Action → Prop := fun a => ∃ x, a = .topUp x

private theorem topUpSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger foldWorld w' obs 0)
    (tx : identity = 103)
    (input : namedInput obs carrier.reference = some carrier)
    (created : obs.outputs[0]? = some toppedUp) :
    SpendAccepted p env active 11 (⟨identity, obs, 0, ledger⟩ : Transaction _ _) registered
      carrier toppedUp (.topUp 2) 3 { poolIn := 2 } (.present toppedUpLive) := by
  subst tx
  exact ⟨input, ⟨⟨created, rfl⟩, trivial, fun _ h => by cases h⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h), Step.topUp 3 2 rfl (by decide), rfl, rfl⟩

theorem topUp_admits_diverted_payment : CheckpointPaymentNeeded isTopUp :=
  paymentWitness (action := .topUp 2) (payer := ⟨6, none⟩) (tx := 103) (index := 2)
    (obs := topUpObs) (identity := 103)
    ⟨2, rfl⟩ journey_run (keepPath Examples.env (by decide)) foldReach topUpLedger (by ledger)
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)
    (topUpSpend _ _ rfl rfl rfl) (topUpSpend _ _ rfl rfl rfl)
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)

theorem topUp_admits_foreign_mint : CheckpointScriptNeeded isTopUp foreignMint :=
  scriptWitness (action := .topUp 2) ⟨2, rfl⟩ journey_run (keepPath Examples.env (by decide)) foldReach
    (obs := topUpObs) (identity := 103) (by ledger) (by decide) (by decide) (by decide)
    (topUpSpend _ _ rfl rfl rfl) (by decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem topUp_admits_foreign_spend : CheckpointScriptNeeded isTopUp foreignSpend :=
  scriptWitness (action := .topUp 2) ⟨2, rfl⟩ journey_run (keepPath Examples.env (by decide)) foldReach
    (obs := topUpObs) (identity := 103) (by ledger) (by decide) (by decide) (by decide)
    (topUpSpend _ _ rfl rfl rfl) (by decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem topUp_admits_foreign_run : CheckpointScriptNeeded isTopUp foreignRun :=
  scriptWitness (action := .topUp 2) ⟨2, rfl⟩ journey_run (keepPath Examples.env (by decide)) foldReach
    (obs := topUpObs) (identity := 103) (by ledger) (by decide) (by decide) (by decide)
    (topUpSpend _ _ rfl rfl rfl) (by decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ## Freeze

With a premium of five the run's first rotation drains the pool, so the checkpoint can be
frozen next. -/

def isFreeze : Checkpoint.Action → Prop := fun a => ∃ sn payee, a = .freeze sn payee

private abbrev drainedSys : Sys := registered.set 11 (.present { live with sn := 1, epoch := 1, pool := 0 })
  (some (.rotation origin.inception (Duplicity.writerFixture 11 1 .rotation)))

private theorem drainedPath (env : SystemEnv)
    (history : (Sys.init deployment).initialHistory (env 11) 11 registration.request.datum =
      some origin.inception)
    (read : (env 11).rotationTo 0 0 1 = true)
    (correspondence : AdvanceCorrespondence (env 11) (.rotate 1 .keep 6) (.present live) carrier drainObs)
    (writer : registered.localWriter (env 11) 11 (.rotate 1 .keep 6) =
      some (some (.rotation origin.inception (Duplicity.writerFixture 11 1 .rotation)))) :
    CarrierHistory p5 env (releaseTerms p5) active 11 ((registered, drainedSys, drained) :: start) drainedSys
      (after foldWorld drainObs) drained := by
  refine .spend (registeredPath _ _ (registrationEvent _ _ (by decide) history (by decide)))
    ⟨103, drainObs, 0, drainLedger⟩ (action := .rotate 1 .keep 6) (now := 3) (flow := drainFlow)
    (state := .present { live with sn := 1, epoch := 1, pool := 0 }) rfl
    ⟨⟨rfl, rfl⟩, correspondence, fun _ h => by cases h⟩ ⟨rfl, rfl⟩ (fun _ _ h => by cases h)
    (Step.rotateKeepPaid 3 1 6 read (by decide) (by decide)) rfl (by rw [writer]; rfl) ?_
  rw [writer]
  rfl

private theorem freezeSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger (after foldWorld drainObs) w' obs 0)
    (tx : identity = 106)
    (input : namedInput obs drained.reference = some drained)
    (created : obs.outputs[0]? = some frozen)
    (correspondence : AdvanceCorrespondence (env 11) (.freeze 2 6)
      (drainedSys.states 11) drained obs)
    (read : (env 11).freezeTo 1 1 2 = true)
    (writer : (drainedSys.localWriter (env 11) 11 (.freeze 2 6)).isSome = true) :
    SpendAccepted p5 env active 11 (⟨identity, obs, 0, ledger⟩ : Transaction _ _) drainedSys
      drained frozen (.freeze 2 6) 4 freezeFlow (.present frozenLive) := by
  subst tx
  exact ⟨input, ⟨⟨created, rfl⟩, correspondence, fun _ h => by cases h⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h), Step.freeze 4 2 6 read (by decide) (by decide) rfl rfl, rfl, writer⟩

theorem freeze_admits_diverted_payment : CheckpointPaymentNeeded isFreeze :=
  paymentWitness (action := .freeze 2 6) (payer := ⟨6, none⟩) (tx := 106) (index := 3)
    (obs := freezeObs) (identity := 106) ⟨2, 6, rfl⟩ journey_drain
    (drainedPath Examples.env (by decide) (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ rfl)
    drainReach freezeLedger (by ledger)
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)

theorem freeze_admits_foreign_mint : CheckpointScriptNeeded isFreeze foreignMint :=
  scriptWitness (action := .freeze 2 6) ⟨2, 6, rfl⟩ journey_drain
    (drainedPath (readsMint .freeze [(alien, 1)] Examples.env) (by decide) (by decide)
      ⟨rfl, _, rfl, rfl, rfl⟩ rfl)
    drainReach (obs := freezeObs) (identity := 106) (by ledger) (by decide) (by decide) (by decide)
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (by decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem freeze_admits_foreign_spend : CheckpointScriptNeeded isFreeze foreignSpend :=
  scriptWitness (action := .freeze 2 6) ⟨2, 6, rfl⟩ journey_drain
    (drainedPath Examples.env (by decide) (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ rfl)
    drainReach (obs := freezeObs) (identity := 106) (by ledger) (by decide) (by decide) (by decide)
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (by decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem freeze_admits_foreign_run : CheckpointScriptNeeded isFreeze foreignRun :=
  scriptWitness (action := .freeze 2 6) ⟨2, 6, rfl⟩ journey_drain
    (drainedPath Examples.env (by decide) (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ rfl)
    drainReach (obs := freezeObs) (identity := 106) (by ledger) (by decide) (by decide) (by decide)
    (freezeSpend _ _ rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide))
    (by decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ## Conviction -/

def isConvict : Checkpoint.Action → Prop := fun a => ∃ payee c, a = .convict payee c

private abbrev rotationEdges := (registered, rotated, advanced) :: start

private theorem rotatedPath (env : SystemEnv)
    (history : (Sys.init deployment).initialHistory (env 11) 11 registration.request.datum =
      some origin.inception)
    (read : (env 11).rotationTo 0 0 1 = true)
    (correspondence : AdvanceCorrespondence (env 11) (.rotate 1 .keep 6) (.present live) carrier advanceObs)
    (writer : registered.localWriter (env 11) 11 (.rotate 1 .keep 6) =
      some (some (.rotation origin.inception (Duplicity.writerFixture 11 1 .rotation)))) :
    CarrierHistory p env (releaseTerms p) active 11 rotationEdges rotated advancedWorld advanced := by
  refine .spend (keepPath env history) ⟨103, advanceObs, 0, advanceLedger⟩
    (action := .rotate 1 .keep 6) (now := 3) (flow := rotatedFlow) (state := .present rotatedLive)
    rfl ⟨⟨rfl, rfl⟩, correspondence, fun _ h => by cases h⟩ ⟨rfl, rfl⟩ (fun _ _ h => by cases h)
    (Step.rotateKeepPaid 3 1 6 read (by decide) (by decide)) rfl (by rw [writer]; rfl) ?_
  rw [writer]
  rfl

private theorem openedPath (env : SystemEnv)
    (path : CarrierHistory p env (releaseTerms p) active 11 rotationEdges rotated advancedWorld advanced) :
    CarrierHistory p env (releaseTerms p) active 11 rotationEdges committed pledgeWorld advanced :=
  .retain path ⟨104, pledgeObs, 0, pledgeLedger⟩ (by decide)
    (.openCommitment ⟨commitment, rfl, by decide, rfl⟩) (by rfl)

private theorem convictSpend (env : SystemEnv) {identity : Nat} {obs : Observation} {w'}
    (ledger : ValidLedger pledgeWorld w' obs 0)
    (tx : identity = 105)
    (input : namedInput obs advanced.reference = some advanced)
    (created : obs.outputs[0]? = some convicted)
    (presented : ((env 11).convictionSpend 1 1).map Registry.Conviction.output = some ⟨105, 0⟩)
    (corresponds : (env 11).convictionReads.corresponds advanced.reference convicted.reference
      advanced.credential obs.assets)
    (rival : (env 11).acceptsRival 1 1 = true)
    (entitled : commitment.entitles (env 11) rotatedLive 7 5)
    (writer : (committed.localWriter (env 11) 11 (.convict 7 commitment)).isSome = true) :
    SpendAccepted p env active 11 (⟨identity, obs, 0, ledger⟩ : Transaction _ _) committed
      advanced convicted (.convict 7 commitment) 5 convictFlow
      (.terminationPending rotatedLive.hash) := by
  subst tx
  refine ⟨input, ⟨⟨created, rfl⟩, trivial, fun key h => ?_⟩, ⟨rfl, rfl⟩,
    (by intro _ _ h; cases h), Step.convict 5 7 commitment rival entitled, by unfold Sys.revealOpen; decide, writer⟩
  cases h
  exact ⟨presented, corresponds⟩

theorem convict_admits_diverted_payment : CheckpointPaymentNeeded isConvict :=
  paymentWitness (action := .convict 7 commitment) (payer := ⟨7, none⟩) (tx := 105) (index := 4)
    (obs := convictionObs) (identity := 105) ⟨7, commitment, rfl⟩ journey_run
    (openedPath Examples.env
      (rotatedPath Examples.env (by decide) (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ rfl))
    pledgeReach convictionLedger (by ledger)
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)
    (convictSpend _ _ rfl rfl rfl (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide)
      (by decide))
    (convictSpend _ _ rfl rfl rfl (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide)
      (by decide))
    (by decide) (by decide) (by decide) (by decide) (by decide) (by decide)

theorem convict_admits_foreign_mint : CheckpointScriptNeeded isConvict foreignMint :=
  scriptWitness (action := .convict 7 commitment) ⟨7, commitment, rfl⟩ journey_run
    (openedPath (convictionReadsMint [(alien, 1)] Examples.env)
      (rotatedPath _ (by decide) (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ rfl))
    pledgeReach (obs := convictionObs) (identity := 105) (by ledger) (by decide) (by decide)
    (by decide)
    (convictSpend _ _ rfl rfl rfl (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide)
      (by decide))
    (by decide) (fun d script ex _ => foreignMint_violates _ d script ex)

theorem convict_admits_foreign_spend : CheckpointScriptNeeded isConvict foreignSpend :=
  scriptWitness (action := .convict 7 commitment) ⟨7, commitment, rfl⟩ journey_run
    (openedPath Examples.env
      (rotatedPath Examples.env (by decide) (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ rfl))
    pledgeReach (obs := convictionObs) (identity := 105) (by ledger) (by decide) (by decide)
    (by decide)
    (convictSpend _ _ rfl rfl rfl (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide)
      (by decide))
    (by decide) (fun d script ex isScript => foreignSpend_violates _ d script ex isScript)

theorem convict_admits_foreign_run : CheckpointScriptNeeded isConvict foreignRun :=
  scriptWitness (action := .convict 7 commitment) ⟨7, commitment, rfl⟩ journey_run
    (openedPath Examples.env
      (rotatedPath Examples.env (by decide) (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ rfl))
    pledgeReach (obs := convictionObs) (identity := 105) (by ledger) (by decide) (by decide)
    (by decide)
    (convictSpend _ _ rfl rfl rfl (by decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by decide) (by decide)
      (by decide))
    (by decide) (fun d script ex _ => foreignRun_violates _ d script ex)

/-! ## Registration

The checkpoint's registration is the registry fold: the history starts at the output the fold
creates, in the transaction the fold is. Each altered fold starts it too, in its own world. -/

theorem registeredPathOf (f : FoldObservation) (o : Observation)
    (ledger : ValidLedger requestWorld (foldAfter requestWorld f) o 0)
    (created : o.outputs[1]? = some carrier) :
    CarrierHistory p Examples.env (releaseTerms p) active 11 start registered
      (foldAfter requestWorld f) carrier :=
  .register (.init Examples.deployment)
    (registrationEvent _ _ (by decide) (by decide) (by decide)) rfl (origin := origin) rfl
    (live := live) rfl ⟨102, o, 0, ledger⟩ rfl ⟨created, rfl⟩ ⟨rfl, rfl⟩

/-- The checkpoint register row for one altered registry fold. -/
def RegisterRow (edit : Edit) : Prop :=
  Journey p ∧ Reach (foldAfter requestWorld (edit.applyFold foldObs)) ∧
  fold .none i.hash i.code commit release (edit.applyFold foldObs) = true ∧
  accepted (releaseTerms p) aenv rp p release (edit.apply foldedObs) = true ∧
  CarrierHistory p Examples.env (releaseTerms p) active 11 start registered
    (foldAfter requestWorld (edit.applyFold foldObs)) carrier

theorem register_binds_diverted_payment : RegisterRow diverted :=
  ⟨journey_run, reachFold requestReach _ (by ledger) List.mem_cons_self (by decide) rfl,
    by decide, by decide, registeredPathOf (diverted.applyFold foldObs) (diverted.apply foldedObs) (by ledger) rfl⟩

theorem register_binds_foreign_mint : RegisterRow foreignMint :=
  ⟨journey_run, reachFold requestReach _ (by ledger) List.mem_cons_self (by decide) rfl,
    by decide, by decide, registeredPathOf (foreignMint.applyFold foldObs) (foreignMint.apply foldedObs) (by ledger) rfl⟩

theorem register_binds_foreign_spend : RegisterRow foreignSpend :=
  ⟨journey_run, reachFold requestReach _ (by ledger) List.mem_cons_self (by decide) rfl,
    by decide, by decide, registeredPathOf (foreignSpend.applyFold foldObs) (foreignSpend.apply foldedObs) (by ledger) rfl⟩

theorem register_binds_foreign_run : RegisterRow foreignRun :=
  ⟨journey_run, reachFold requestReach _ (by ledger) List.mem_cons_self (by decide) rfl,
    by decide, by decide, registeredPathOf (foreignRun.applyFold foldObs) (foreignRun.apply foldedObs) (by ledger) rfl⟩

/-! ## Commitment opening, reveal and sweep: the model says nothing

The history keeps the checkpoint across any ledger transaction that leaves it unspent,
whatever that transaction's outputs, mints and scripts are. -/

theorem commitment_transaction_unconstrained {p env edges w w' out} {before next : Sys}
    (path : CarrierHistory p env (releaseTerms p) active 11 edges before w out)
    (tx : Transaction w w') (unspent : out.reference ∉ tx.observation.assets.spent)
    (event : SysStep p env before next) (frame : next.states 11 = before.states 11) :
    CarrierHistory p env (releaseTerms p) active 11 edges next w' out :=
  .retain path tx unspent event frame

/-- The model's commitment events that keep this checkpoint: opening, reveal and sweep. -/
theorem commitment_events (p : Checkpoint.Params) (env : SystemEnv) :
    OpenEvent rotated committed ∧ SysStep p env committed (committed.retire 1) ∧
    (ClosingEvent.reveal 10).Occurs p env committed (committed.retire 1) commitment ∧
    (ClosingEvent.sweep 21).Occurs p env committed (committed.retire 1) commitment := by
  refine ⟨⟨commitment, rfl, by decide, rfl⟩, ?_, ⟨rfl, by decide, by decide, rfl⟩,
    ⟨rfl, by decide, rfl⟩⟩
  exact ClosingEvent.system_step (event := .sweep 21) (c := commitment) ⟨rfl, by decide, rfl⟩

end CardanoKeri.Necessity
