import CardanoKeri.Signer.Acceptance
import CardanoKeri.CheckpointSuspensionScenarios

/-! # The run the witnesses live in

One execution of the model in which every step the statements constrain runs once, with its
funding, over the public registry's reachable worlds (`CandidateReachable`): creation, booking,
fold, return, rotation, conviction, termination booking and terminating fold. The run follows
`ApplicationCustodyExample`, adding the payer's own funding to each transaction and returning its
change in the last output.

Names and datum tables are finite, as in that example. The names used are distinct per preimage
kind (`code`), so no witness rests on two preimages sharing a name.

The definitions, the ledger relation of each transaction and the reachability of each world are
brought in from the necessity study (`explore/rdf-nothing-but-payments`, `Necessity/History.lean`
at 2659e018). Each ledger and reachability fact is a small proof by `decide`. -/

set_option autoImplicit false

namespace CardanoKeri.Signer.Run
open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody
open CardanoKeri.Checkpoint CardanoKeri.Checkpoint.Examples
open CardanoKeri.Registry.Examples (registration termination)

set_option maxRecDepth 20000
set_option maxHeartbeats 4000000

/-! ## The deployment -/

def release : PublishedRelease := ⟨7, 71, 8, 8⟩
def seed : OutRef := ⟨90, 0⟩
def rid : TokenId := ⟨8, 9⟩

def code : Preimage → List Nat
  | .state .. => [9]
  | .locator _ => [12]
  | .active .. => [11]
  | .applicationConfiguration _ => [3]
  | .registrationApproval .. => [4]
  | .terminationApproval .. => [5]

def data : RegistrationData := ⟨rid, 11, 42, 42, ⟨111, none⟩, 777, 14, 1, 6, 6⟩

/-- Datum 778 is the rotated state, 779 the convicted datum, 780 the topped-up state and
782 the frozen state. -/
def checkpointDatums : Nat → Option CardanoKeri.ConsumerIdentity.DecodedDatum
  | 777 => some ⟨11, (State.checkpointLive live).datumFacts⟩
  | 778 => some ⟨11, (State.checkpointLive rotatedLive).datumFacts⟩
  | 779 => some ⟨11, .checkpointConvicted rotatedLive.hash⟩
  | 780 => some ⟨11, .checkpointLive ⟨0, 0, false, false, 1, 42, 0, true⟩⟩
  | 782 => some ⟨11, .checkpointLive ⟨1, 1, false, true, 1, 42, 0, false⟩⟩
  | _ => none

def i : Interpretation where
  economicsOf := fun _ => ⟨Registry.Examples.p, Checkpoint.Examples.p⟩
  hash := fun bytes => bytes.headD 0
  code := code
  keyOf := id
  decode := fun raw => if raw == 700 then some (.registration data) else none
  decodeConfiguration := fun raw => if raw == 701 then some ⟨⟨2, 1, 5, 0, 1⟩, 111⟩ else none
  decodersDisjoint := by
    intro raw h
    by_cases h700 : raw == 700
    · have : raw = 700 := by simpa using h700
      subst this
      decide
    · simp [h700] at h
  decodeCheckpoint := checkpointDatums
  -- payment credential 42 with stake part 77 is written 4277, with stake part 78 it is written 4278
  addressOf := fun raw =>
    if raw = 4277 then ⟨42, some 77⟩ else if raw = 4278 then ⟨42, some 78⟩ else ⟨raw, none⟩
  addressOf_plain := by intro raw; by_cases h : raw = 4277 <;> by_cases h' : raw = 4278 <;> simp [h, h']
  addressOf_credential := by
    intro raw; by_cases h : raw = 4277 <;> by_cases h' : raw = 4278 <;> simp [h, h']
  ledgerBytes := fun a => match a with
    | ⟨c, none⟩ => if c = 4277 ∨ c = 4278 then none else some c
    | ⟨c, some s⟩ => if c = 42 ∧ s = 77 then some 4277 else if c = 42 ∧ s = 78 then some 4278 else none
  ledgerBytes_injective := by
    rintro ⟨c, _ | s⟩ ⟨c', _ | s'⟩ bytes h h' <;> grind
  deployedAt := fun c => if c = 111 then some ⟨rid, Registry.Examples.p, Suspension.Scenarios.p⟩ else none
  decodeRepayment := fun raw =>
    if raw == 800 then some origin.carrierRef else if raw == 801 then some ⟨103, 0⟩
    else if raw == 802 then some registration.request.reference
    else if raw == 803 then some ⟨95, 3⟩ else none
  repaymentDisjoint := by
    intro raw h
    by_cases h800 : raw == 800
    · have : raw = 800 := by simpa using h800
      subst this
      decide
    · by_cases h801 : raw == 801
      · have : raw = 801 := by simpa using h801
        subst this
        decide
      · by_cases h802 : raw == 802
        · have : raw = 802 := by simpa using h802
          subst this
          decide
        · by_cases h803 : raw == 803
          · have : raw = 803 := by simpa using h803
            subst this
            decide
          · simp [h800, h801, h802, h803] at h
  requestNotCheckpoint := by
    intro raw h
    by_cases h700 : raw == 700
    · have : raw = 700 := by simpa using h700
      subst this
      decide
    · simp [h700] at h
  decodeRecorded := fun _ => none
  requestNotRecorded := fun _ _ => rfl

abbrev rp := Registry.Examples.p
abbrev cp := Checkpoint.Examples.p
def aenv : Application.Env := ⟨Attestation.Fixtures.bookingPolicy⟩
def commit : TrieCommit := List.length

/-- The model's acceptance of a transaction, at this deployment. -/
abbrev Accepted (o : Observation) : Prop := accepted i aenv rp cp release o = true

/-- The public registry's reachability, at this deployment. -/
abbrev Reach := CandidateReachable i.hash i.code commit release

/-! ## Outputs and tokens -/

def active := activeAsset i.hash i.code rid 11
def approval := registrationAsset i.hash i.code release data
def terminationToken := terminationApproval i.hash i.code release rid 11
def bookingAttestation := aenv.bookingAsset release 0 data
def advanceAsset := Attestation.Fixtures.advancePolicy.asset (.spend (.advance 0) 111 ⟨102, 1⟩)
def freezeAsset := Attestation.Fixtures.advancePolicy.asset (.spend (.freeze 0) 111 ⟨103, 0⟩)
def convictionMint := Attestation.Fixtures.convictionMint ⟨103, 0⟩
def locatorToken := locatorAsset i.hash i.code rid

def cash (tx index owner amount : Nat) : ObservedOutput :=
  ⟨⟨tx, index⟩, owner, amount, .empty, [], none⟩

def record : ObservedOutput :=
  ⟨⟨99, 1⟩, 71, 1, .application 701, [(configurationAsset i release rid, 1)], none⟩
def genesisState : ObservedOutput := ⟨⟨99, 0⟩, 8, 2, .root 0, [(rid, 1)], none⟩
def locatorOut : ObservedOutput :=
  ⟨⟨99, 2⟩, 8, 1, .locator seed release.applicationPolicy, [(locatorToken, 1)], none⟩
def registry0 : PublicRegistry := ⟨rid, seed, release.applicationPolicy, genesisState, []⟩
def registry1 : PublicRegistry :=
  ⟨rid, seed, release.applicationPolicy, {genesisState with reference := ⟨102, 0⟩, datum := .root 1},
    Singular.trieSet [] 11 (.known .active)⟩
def registry2 : PublicRegistry :=
  ⟨rid, seed, release.applicationPolicy, {genesisState with reference := ⟨201, 0⟩, datum := .root 1},
    Singular.trieSet registry1.trie 11 (.known .terminal)⟩
def request : ObservedOutput :=
  ⟨registration.request.reference, 71, 17, .application 700, [(approval, 1)], none⟩
def carrier : ObservedOutput := ⟨origin.carrierRef, 111, 14, .application 777, [(active, 1)], none⟩
def advanced : ObservedOutput := ⟨⟨103, 0⟩, 111, 13, .application 778, [(active, 1)], none⟩
def convicted : ObservedOutput := ⟨⟨105, 0⟩, 111, 4, .application 779, [(active, 1)], none⟩
def bookedRequest : ObservedOutput :=
  ⟨termination.request.reference, 71, 3, .empty, [(active, 1), (terminationToken, 1)], none⟩

/-! ## The payer's funding

One unspent output per transaction, so that each branch spends only its own. -/

def seedOut := cash 90 0 42 10
def bookerFunds := cash 91 0 42 30
def pledgeFunds := cash 92 0 7 5
def terminationFunds := cash 93 0 7 10
def folderFunds := cash 94 0 6 10
def returnFunds := cash 95 0 6 10
def terminatingFunds := cash 96 0 6 10
def relayerFunds := cash 97 0 6 10
def hunterFunds := cash 120 0 6 10
/-- A script output outside the deployment, present from the start. -/
def foreignOut := cash 98 0 901 5

/-! ## The transactions -/

def observation (ins outs : List ObservedOutput) (mint : List (TokenId × Int)) (redeemers : Nat)
    (actions : List Application.Action := []) (references : List ObservedOutput := [])
    (invoked : List Nat := []) (interval : Singular.Interval := ⟨2, 3⟩) (donation : Nat := 0) :
    Observation :=
  { assets := ⟨ins.map (·.reference), outs.map (fun o => ⟨o.assets⟩), mint, invoked⟩,
    inputs := ins, outputs := outs, referenceInputs := references.map (·.reference),
    referenceOutputs := references, interval, donation, redeemers, actions }

def openObs := observation (redeemers := 2) [seedOut] [genesisState, record, locatorOut, cash 99 3 42 6]
  [(rid, 1), (locatorToken, 1), (configurationAsset i release rid, 1)]
  [.createConfiguration seed 1] [] [8, 7]

def regObs := observation (redeemers := 3) [bookerFunds]
  [request, {cash 100 1 42 13 with assets := [(bookingAttestation, 1)]}]
  [(approval, 1), (bookingAttestation, 1)] [.bookRegistration 0]
  [record] [7, 51] ⟨0, 1⟩

def foldInputs := [request, genesisState, folderFunds]
def foldOutputs := [registry1.state, carrier, cash 102 2 6 11]
def foldObs : FoldObservation :=
  let view := (observation (redeemers := 4) foldInputs foldOutputs [(approval, -1), (active, 1)]
    (invoked := [8, 7])).assets
  ⟨registry0, registry1, view, foldInputs, foldOutputs,
    [.register request.reference 11 1 14], [], ⟨2, 3⟩, 0, 2⟩
def foldedObs := adapted foldObs record 2 4

def returnObs := observation (redeemers := 2) [request, returnFunds] [{cash 104 0 42 16 with datum := .application 802}, cash 104 1 6 11]
  [(approval, -1)] [.returnRegistration request.reference] [record] [7] ⟨6, 8⟩

def advanceObs := observation (redeemers := 3) [carrier, relayerFunds]
  [advanced, {cash 103 1 6 1 with datum := .application 800},
    {cash 103 2 6 10 with assets := [(advanceAsset, 1)]}]
  [(advanceAsset, 1)] (invoked := [54])

def pledgeObs := observation (redeemers := 1) [pledgeFunds] [cash 110 0 7 5] [] (interval := ⟨3, 4⟩)

def convictionObs := observation (redeemers := 5) [advanced, cash 110 0 7 5]
  [convicted, {cash 105 1 42 6 with datum := .application 801},
    {cash 105 2 7 3 with datum := .application 801},
    {cash 105 3 7 5 with assets := convictionMint.map fun entry => (entry.1, 1)}]
  convictionMint (invoked := [52, 53]) (interval := ⟨5, 6⟩)

def bookObs := observation (redeemers := 2) [convicted, terminationFunds] [bookedRequest, cash 200 1 7 10]
  [(terminationToken, 1)] [.bookTermination convicted.reference 0 rid 11] [record] [7] ⟨6, 7⟩

def terminatingInputs := [registry1.state, bookedRequest, terminatingFunds]
def terminatingOutputs := [registry2.state, cash 201 1 6 11]
def terminatingObs : FoldObservation :=
  let view := (observation (redeemers := 4) terminatingInputs terminatingOutputs
    [(terminationToken, -1), (active, -1)] (invoked := [8, 7])).assets
  ⟨registry1, registry2, view, terminatingInputs, terminatingOutputs,
    [.terminate bookedRequest.reference 11], [], ⟨7, 8⟩, 0, 2⟩
def terminatedObs := adapted terminatingObs record 2 4

/-! ## The worlds -/

/-- The unspent set after a transaction: what it spends leaves, what it creates enters. -/
def afterSpending (w : CandidateWorld) (spent : List OutRef) (outputs : List ObservedOutput) :
    CandidateWorld :=
  {w with unspent := w.unspent.filter (fun x => !spent.contains x.reference) ++ outputs,
          spentReferences := w.spentReferences ++ spent}

def after (w : CandidateWorld) (o : Observation) : CandidateWorld :=
  afterSpending w o.assets.spent o.outputs

def initWorld : CandidateWorld :=
  ⟨[], [seedOut, bookerFunds, pledgeFunds, terminationFunds, folderFunds, returnFunds,
    terminatingFunds, relayerFunds, hunterFunds, foreignOut], [], [], []⟩

def genesisAfter (o : Observation) : CandidateWorld :=
  {after initWorld o with
    registries := [registry0]
    domain := [.state seed release.applicationPolicy, .locator rid]
    genesisLog := [⟨seed, release.applicationPolicy, o.assets, o.outputs⟩]}

def genesisWorld := genesisAfter openObs
def requestWorld := after genesisWorld regObs

def foldAfter (w : CandidateWorld) (f : FoldObservation) : CandidateWorld :=
  {afterSpending w f.assets.spent f.outputs with
    registries := [f.after]
    domain := w.domain ++ f.changes.flatMap (changePreimages f)}

def foldWorld := foldAfter requestWorld foldObs
def advancedWorld := after foldWorld advanceObs
def pledgeWorld := after advancedWorld pledgeObs
def convictionWorld := after pledgeWorld convictionObs
def bookingWorld := after convictionWorld bookObs

/-! ## Ledger consistency and reachability -/

abbrev ValidLedger (before next : CandidateWorld) (o : Observation) (fee : Nat) :=
  LedgerObservationCorrespondence before next o.assets o.inputs o.outputs fee o.donation

instance (o : ObservedOutput) (xs : List ObservedOutput) : Decidable (o ∈ xs) :=
  letI : BEq ObservedOutput := instBEqOfDecidableEq
  inferInstance

/-- Settles the fields of the ledger relation of a concrete transaction. -/
macro "ledger" : tactic => `(tactic| constructor <;> first | rfl | decide)

theorem genesisLedger : ValidLedger initWorld genesisWorld openObs 0 := by ledger
theorem regLedger : ValidLedger genesisWorld requestWorld regObs 0 := by ledger
theorem foldLedger : ValidLedger requestWorld foldWorld foldedObs 0 := by ledger
theorem returnLedger : ValidLedger requestWorld (after requestWorld returnObs) returnObs 0 := by ledger
theorem advanceLedger : ValidLedger foldWorld advancedWorld advanceObs 0 := by ledger
theorem pledgeLedger : ValidLedger advancedWorld pledgeWorld pledgeObs 0 := by ledger
theorem convictionLedger : ValidLedger pledgeWorld convictionWorld convictionObs 0 := by ledger
theorem bookingLedger : ValidLedger convictionWorld bookingWorld bookObs 1 := by ledger
theorem terminatingLedger :
    ValidLedger bookingWorld (foldAfter bookingWorld terminatingObs) terminatedObs 0 := by ledger

theorem initReach : Reach initWorld :=
  .initial _ (by decide) (by
    simp [seedOut, bookerFunds, pledgeFunds, terminationFunds, folderFunds, returnFunds,
      terminatingFunds, relayerFunds, hunterFunds, foreignOut, cash, assetSupport])

/-- A transaction of the registry's creation is a reachable step. -/
theorem reachGenesis (o : Observation)
    (ledger : ValidLedger initWorld (genesisAfter o) o 0)
    (opened : genesis .none i.hash i.code commit release seed release.applicationPolicy
      o.assets o.outputs = true)
    (noState : ∀ input ∈ o.inputs, input.credential ≠ release.statePolicy)
    (state : genesisState ∈ o.outputs)
    (configured : ∃ out ∈ o.outputs, quantity out
      (configurationToken i.hash i.code release.applicationPolicy registry0.identity) > 0) :
    Reach (genesisAfter o) :=
  .genesis initReach seed release.applicationPolicy _ _ _ registry0 0 o.donation ledger opened
    noState (by decide) rfl rfl state configured (by decide) rfl (by decide) rfl rfl rfl

/-- A transaction that touches neither the state script nor its policy is a reachable step. -/
theorem reachNeutral {before : CandidateWorld} (past : Reach before) (o : Observation)
    (fee : Nat) (ledger : ValidLedger before (after before o) o fee)
    (mint : policyDelta o.assets release.statePolicy [] = true)
    (noState : ∀ input ∈ o.inputs, input.credential ≠ release.statePolicy)
    (untouched : ∀ r ∈ before.registries, r.state.reference ∉ o.assets.spent) :
    Reach (after before o) :=
  .neutral past _ _ _ _ _ ledger mint noState untouched rfl rfl rfl

/-- A fold the registry accepts, on a ledger-consistent transaction, is a reachable step. -/
theorem reachFold {w : CandidateWorld} (past : Reach w) (f : FoldObservation) (redeemers : Nat)
    (ledger : ValidLedger w (foldAfter w f) (adapted f record f.donation redeemers) f.fee)
    (present : f.before ∈ w.registries)
    (folded : fold .none i.hash i.code commit release f = true)
    (registries : [f.after] = w.registries.map fun registry =>
      if registry.identity == f.before.identity then f.after else registry) :
    Reach (foldAfter w f) :=
  .fold past f ledger present folded registries rfl rfl

theorem genesisReach : Reach genesisWorld :=
  reachGenesis openObs genesisLedger (by decide) (by decide) (by decide) (by decide)

theorem requestReach : Reach requestWorld :=
  reachNeutral genesisReach regObs 0 regLedger (by decide) (by decide) (by decide)

theorem foldReach : Reach foldWorld :=
  reachFold requestReach foldObs 4 foldLedger List.mem_cons_self (by decide) rfl

theorem advancedReach : Reach advancedWorld :=
  reachNeutral foldReach advanceObs 0 advanceLedger (by decide) (by decide) (by decide)

theorem pledgeReach : Reach pledgeWorld :=
  reachNeutral advancedReach pledgeObs 0 pledgeLedger (by decide) (by decide) (by decide)

theorem convictionReach : Reach convictionWorld :=
  reachNeutral pledgeReach convictionObs 0 convictionLedger (by decide) (by decide) (by decide)

theorem bookingReach : Reach bookingWorld :=
  reachNeutral convictionReach bookObs 1 bookingLedger (by decide) (by decide) (by decide)

/-! ## The application accepts the run's transactions -/

theorem openAccepted : Accepted openObs := by decide
theorem regAccepted : Accepted regObs := by decide
theorem foldAccepted : Accepted foldedObs := by decide
theorem returnAccepted : Accepted returnObs := by decide
theorem bookAccepted : Accepted bookObs := by decide
theorem terminatingAccepted : Accepted terminatedObs := by decide
theorem terminatingFolded :
    fold .none i.hash i.code commit release terminatingObs = true := by decide

end CardanoKeri.Signer.Run
