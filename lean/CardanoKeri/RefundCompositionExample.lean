import CardanoKeri.RefundCompositionProof
import CardanoKeri.InceptionPrefix
import CardanoKeri.CheckpointLifecycleExamples

/-! # The reproduced double satisfaction, reached through the model's own steps

A checkpoint is registered with refund address 42 and rotated; a second request
naming the same refund address is booked and its processing time passes; a
commitment is opened against the checkpoint and its duplicity is proved by the
rival evidence. One transaction then convicts the checkpoint (the conviction
owes address 42 the held bond and pool, 6) and returns the expired request (the
return owes address 42 the request's value less the tip, 16). That transaction
pays address 42 once, 16 (the larger of the two), and sends the difference to
the submitter's change.

Every state is reached by a step of the model: the registry's genesis,
the two bookings, the fold, the advance and the commitment's opening are
ledger transactions of the public registry model (`CandidateReachable`), and
the checkpoint's life is a `CarrierHistory` ending in the conviction spend of
the transaction under test. The fixtures follow
`ApplicationCustodyExample.lean`, whose definitions are private to it: the
interpretation, the parameters and the world builders are rebuilt here, with a
second request, and with the conviction's attestation read from the
transaction that also returns the request (its mint field carries the burn of
the request's approval, so the example's one-conviction read does not apply). -/
namespace CardanoKeri.Application.Custody.RefundExample

open SingularApplicationHeld
open Checkpoint Checkpoint.Examples
set_option maxRecDepth 8192

private def release : PublishedRelease := ⟨7, 71, 8, 8⟩
private def seed : Singular.OutRef := ⟨90, 0⟩
private def rid : Singular.TokenId := ⟨8, 9⟩
private def target := Preimage.terminationApproval rid 11
/-- The names of the fixture: every preimage kind has its own name, the two
registration approvals are told apart by their key. -/
private def code (preimage : Preimage) : List Nat :=
  if preimage = target then [5] else
  match preimage with
  | .state _ _ => [9]
  | .locator _ => [12]
  | .active .. => [11]
  | .applicationConfiguration _ => [3]
  | .registrationApproval _ key _ _ _ => if key = 12 then [13] else [4]
  | .terminationApproval .. => [0]

/-- The first request: AID 11, refund address 42. -/
private def data : RegistrationData :=
  ⟨rid, 11, 42, 42, ⟨111, none⟩, 777, 14, 1, 6, 6⟩
/-- The second request: AID 12, the same refund address 42; booked in the same
slot, so its process deadline is slot 6 as well. -/
private def data2 : RegistrationData :=
  ⟨rid, 12, 42, 42, ⟨111, none⟩, 790, 14, 1, 6, 6⟩

private def i : Interpretation where
  economicsOf := fun _ => ⟨Registry.Examples.p, Checkpoint.Examples.p⟩
  hash := fun bytes => bytes.headD 0
  code := code
  keyOf := id
  decode := fun raw =>
    if raw == 700 then some (.registration data)
    else if raw == 702 then some (.registration data2) else none
  decodeConfiguration := fun raw => if raw == 701 then some ⟨⟨2, 1, 5, 0, 1⟩, 111⟩ else none
  decodersDisjoint := by
    intro raw h
    by_cases h700 : raw == 700
    · have : raw = 700 := by simpa using h700
      subst this
      decide
    · by_cases h702 : raw == 702
      · have : raw = 702 := by simpa using h702
        subst this
        decide
      · simp [h700, h702] at h
  decodeCheckpoint := fun raw => match raw with
    | 777 => some ⟨11, (State.present live).datumFacts⟩
    | 778 => some ⟨11, (State.present rotatedLive).datumFacts⟩
    | 779 => some ⟨11, .terminationPending rotatedLive.hash⟩
    | 790 => some ⟨12, (State.present ⟨0, 0, false, false, 1, 42, 0, false⟩).datumFacts⟩
    | _ => none
  refundTo := some
  decodeRepayment := fun raw =>
    if raw == 800 then some origin.carrierRef
    else if raw == 801 then some ⟨103, 0⟩
    else if raw == 802 then some ⟨101, 0⟩ else none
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
        · simp [h800, h801, h802] at h
  requestNotCheckpoint := by
    intro raw h
    by_cases h700 : raw == 700
    · have : raw = 700 := by simpa using h700
      subst this
      decide
    · by_cases h702 : raw == 702
      · have : raw = 702 := by simpa using h702
        subst this
        decide
      · simp [h700, h702] at h

private def active := activeAsset i.hash i.code rid 11
private def approval := registrationAsset i.hash i.code release data
private def approval2 := registrationAsset i.hash i.code release data2
private def commit : TrieCommit := List.length
private def aenv : Application.Env := ⟨Attestation.Fixtures.bookingPolicy⟩
private def bookingAttestation := aenv.bookingAsset release 0 data
private def bookingAttestation2 := aenv.bookingAsset release 0 data2
private abbrev rp := Registry.Examples.p

private def cash (tx ix owner amount : Nat) : ObservedOutput :=
  ⟨⟨tx, ix⟩, owner, amount, .empty, [], none⟩
private def record : ObservedOutput :=
  ⟨⟨99, 1⟩, 71, 1, .application 701, [(configurationAsset i release rid, 1)], none⟩
private def genesisState : ObservedOutput := ⟨⟨99, 0⟩, 8, 2, .root 0, [(rid, 1)], none⟩
private def locatorToken := locatorAsset i.hash i.code rid
private def locatorOut : ObservedOutput :=
  ⟨⟨99, 2⟩, 8, 1, .locator seed release.applicationPolicy, [(locatorToken, 1)], none⟩
private def registry0 : PublicRegistry := ⟨rid, seed, release.applicationPolicy, genesisState, []⟩
private def registry1 : PublicRegistry :=
  ⟨rid, seed, release.applicationPolicy, {genesisState with reference := ⟨102, 0⟩, datum := .root 1},
    Singular.trieSet [] 11 (.known .active)⟩
/-- The first request, as the registry example books it. -/
private def request : ObservedOutput :=
  ⟨Registry.Examples.registration.request.reference, 71, 17, .application 700, [(approval, 1)], none⟩
/-- The second request, booked in its own transaction 101. -/
private def request2 : ObservedOutput :=
  ⟨⟨101, 0⟩, 71, 17, .application 702, [(approval2, 1)], none⟩
private def carrier : ObservedOutput :=
  ⟨origin.carrierRef, 111, 14, .application 777, [(active, 1)], none⟩
private def advanced : ObservedOutput := ⟨⟨103, 0⟩, 111, 13, .application 778, [(active, 1)], none⟩
private def convicted : ObservedOutput := ⟨⟨105, 0⟩, 111, 4, .application 779, [(active, 1)], none⟩

private def observation (ins outs : List ObservedOutput) (mint : List (Singular.TokenId × Int))
    (actions : List Application.Action := []) (references : List ObservedOutput := [])
    (invoked : List Nat := []) (interval : Singular.Interval := ⟨2, 3⟩) (donation := 0) :
    Observation :=
  { assets := ⟨ins.map (·.reference), outs.map (fun o => ⟨o.assets⟩), mint, invoked⟩,
    inputs := ins, outputs := outs, referenceInputs := references.map (·.reference),
    referenceOutputs := references, interval, donation, actions }

private def seedOut := cash 90 0 42 4
private def funds := cash 91 0 42 18
private def funds2 := cash 94 0 42 18
private def pledgeFunds := cash 92 0 7 1
private def openObs := observation [seedOut] [genesisState, record, locatorOut]
  [(rid, 1), (locatorToken, 1), (configurationAsset i release rid, 1)]
  [.createConfiguration seed 1] [] [8]
private def regObs := observation [funds]
  [request, {cash 100 1 42 1 with assets := [(bookingAttestation, 1)]}]
  [(approval, 1), (bookingAttestation, 1)] [.bookRegistration 0]
  [record] [approval.policy, aenv.bookingPolicy.id] ⟨0, 1⟩
/-- The booking of the second request: the same shape as the first, its own
approval and booking attestation. -/
private def regObs2 := observation [funds2]
  [request2, {cash 101 1 42 1 with assets := [(bookingAttestation2, 1)]}]
  [(approval2, 1), (bookingAttestation2, 1)] [.bookRegistration 0]
  [record] [approval2.policy, aenv.bookingPolicy.id] ⟨0, 1⟩

#guard accepted i aenv rp Checkpoint.Examples.p release openObs
#guard accepted i aenv rp Checkpoint.Examples.p release regObs
#guard accepted i aenv rp Checkpoint.Examples.p release regObs2

private def foldObs : FoldObservation :=
  let ins := [request, genesisState]
  let outs := [registry1.state, carrier, cash 102 2 6 1]
  let view := (observation ins outs [(approval, -1), (active, 1)]).assets
  ⟨registry0, registry1, view, ins, outs, [.register request.reference 11 1 14], [], ⟨2, 3⟩, 0, 2⟩
private def advanceAsset :=
  Attestation.Fixtures.advancePolicy.asset (.spend .advance carrier.credential carrier.reference)
private def advanceObs := observation [carrier] [advanced, {cash 103 1 6 1 with datum := .application 800, assets := [(advanceAsset, 1)]}]
  [(advanceAsset, 1)] (invoked := [advanceAsset.policy])
private def pledgeOut := cash 104 0 7 1
private def pledgeObs := observation [pledgeFunds] [pledgeOut] [] (interval := ⟨3, 4⟩)
private def convictionMint := Attestation.Fixtures.convictionMint advanced.reference

/-- **The reproduced transaction.** It spends the rotated checkpoint (13) with
the opener's pledge (1) and the expired second request (17); it returns the
request to its refund address 42 with one output of 16, the larger of what the
conviction (6) and the return (16) owe it; the convictor's payee 7 receives its
deposit share and the attestations; the checkpoint's pending output stays; the
rest, 7, is the submitter's change. The return burns the request's approval, so
the mint carries the two conviction attestations and that burn. -/
private def reproducedObs (datum : OutputDatum) :=
  observation [advanced, pledgeOut, request2]
    [convicted, {cash 105 1 42 16 with datum := datum},
     {cash 105 2 7 4 with datum := .application 801, assets := convictionMint.map fun entry => (entry.1, 1)},
     cash 105 3 5 7]
    (convictionMint ++ [(approval2, -1)]) [.returnRegistration request2.reference] [record]
    [52, 53, approval2.policy] ⟨6, 7⟩

/-- The reproduced transaction with no repayment datum on the output that pays address 42. -/
private def combinedObs := reproducedObs .empty

/-- **The transaction that pays both refunds exactly.** The same inputs, the same two steps; the
output that paid address 42 once is two outputs, the return's 16 naming the request and the
conviction's refund 6 naming the checkpoint. Address 42 is paid exactly what its two steps owe it
(22), nothing more; the lovelace left over (1) is the fee. Its outputs carry the same assets as the
reproduced transaction's, position by position. -/
private def fullObs :=
  observation [advanced, pledgeOut, request2]
    [convicted, {cash 105 1 42 16 with datum := .application 802},
     {cash 105 2 7 4 with datum := .application 801, assets := convictionMint.map fun entry => (entry.1, 1)},
     {cash 105 3 42 6 with datum := .application 801}]
    (convictionMint ++ [(approval2, -1)]) [.returnRegistration request2.reference] [record]
    [52, 53, approval2.policy] ⟨6, 7⟩

private def advanceWorld (w : CandidateWorld) (o : Observation) : CandidateWorld :=
  {w with unspent := w.unspent.filter (fun x => !o.assets.spent.contains x.reference) ++ o.outputs,
          spentReferences := w.spentReferences ++ o.assets.spent}
private def initWorld : CandidateWorld :=
  ⟨[], [seedOut, funds, funds2, pledgeFunds], [], [], []⟩
private def genesisWorld := {advanceWorld initWorld openObs with
  registries := [registry0]
  domain := [.state seed release.applicationPolicy, .locator rid]
  genesisLog := [⟨seed, release.applicationPolicy, openObs.assets, openObs.outputs⟩]}
private def requestWorld := advanceWorld genesisWorld regObs
private def request2World := advanceWorld requestWorld regObs2
private def foldedObs := adapted foldObs record 2
private def foldWorld := {advanceWorld request2World foldedObs with
  registries := [registry1]
  domain := genesisWorld.domain ++ foldObs.changes.flatMap (changePreimages foldObs)}
private def advancedWorld := advanceWorld foldWorld advanceObs
private def pledgeWorld := advanceWorld advancedWorld pledgeObs
private def convictionWorld := advanceWorld pledgeWorld combinedObs

private abbrev ValidLedger (before after : CandidateWorld) (o : Observation) :=
  LedgerObservationCorrespondence before after o.assets o.inputs o.outputs 0 o.donation

local instance (o : ObservedOutput) (xs : List ObservedOutput) : Decidable (o ∈ xs) :=
  letI : BEq ObservedOutput := instBEqOfDecidableEq
  inferInstance

private theorem genesisLedger : ValidLedger initWorld genesisWorld openObs := by
  constructor <;> first | rfl | decide
private theorem regLedger : ValidLedger genesisWorld requestWorld regObs := by
  constructor <;> first | rfl | decide
private theorem reg2Ledger : ValidLedger requestWorld request2World regObs2 := by
  constructor <;> first | rfl | decide
private def foldTx : Transaction request2World foldWorld :=
  ⟨102, foldedObs, 0, by constructor <;> first | rfl | decide⟩
private def advanceTx : Transaction foldWorld advancedWorld :=
  ⟨103, advanceObs, 0, by constructor <;> first | rfl | decide⟩
private def pledgeTx : Transaction advancedWorld pledgeWorld :=
  ⟨104, pledgeObs, 0, by constructor <;> first | rfl | decide⟩
/-- The reproduced transaction, as a ledger transaction of the world the pledge leaves. -/
private def combinedTx : Transaction pledgeWorld convictionWorld :=
  ⟨105, combinedObs, 0, by constructor <;> first | rfl | decide⟩

private def fullWorld := advanceWorld pledgeWorld fullObs
/-- The transaction that pays both refunds, as a ledger transaction of the world the pledge leaves. -/
private def fullTx : Transaction pledgeWorld fullWorld :=
  ⟨105, fullObs, 1, by constructor <;> first | rfl | decide⟩

#guard !accepted i aenv rp Checkpoint.Examples.p release combinedObs
#guard accepted i aenv rp Checkpoint.Examples.p release fullObs

/-! ## The public registry reaches the world before the transaction -/

private abbrev Reach := CandidateReachable i.hash i.code commit release

private theorem neutral {before after : CandidateWorld} (past : Reach before)
    (tx : Transaction before after)
    (mint : policyDelta tx.observation.assets release.statePolicy [] = true)
    (noStateInput : ∀ input ∈ tx.observation.inputs, input.credential ≠ release.statePolicy)
    (untouched : ∀ r ∈ before.registries, r.state.reference ∉ tx.observation.assets.spent)
    (registries : after.registries = before.registries) (domain : after.domain = before.domain)
    (log : after.genesisLog = before.genesisLog) :
    Reach after :=
  .neutral past _ _ _ _ _ tx.ledger mint noStateInput untouched registries domain log

/-- Given the funded initial world, when genesis, the two bookings, the fold, the
advance and the pledge run, then the world the reproduced transaction runs in is
reachable under the public registry model. -/
theorem world_reachable : Reach pledgeWorld := by
  have initial : Reach initWorld := .initial _ (by decide) (by
    simp [seedOut, funds, funds2, pledgeFunds, cash, assetSupport])
  have deployed : Reach genesisWorld := .genesis initial seed release.applicationPolicy _ _ _ registry0 0 0
    genesisLedger (by decide) (by decide) rfl rfl rfl (List.mem_cons_self) (by decide) (by decide)
    rfl (by decide) rfl rfl rfl
  have requested := neutral deployed (⟨100, regObs, 0, regLedger⟩ : Transaction _ requestWorld)
    (by decide) (by decide) (by decide) rfl rfl rfl
  have requested2 := neutral requested (⟨101, regObs2, 0, reg2Ledger⟩ : Transaction _ request2World)
    (by decide) (by decide) (by decide) rfl rfl rfl
  have folded : Reach foldWorld := .fold requested2 foldObs foldTx.ledger (List.mem_cons_self)
    (by decide) rfl rfl rfl
  have advancedReach := neutral folded advanceTx (by decide) (by decide) (by decide) rfl rfl rfl
  exact neutral advancedReach pledgeTx (by decide) (by decide) (by decide) rfl rfl rfl

/-! ## The checkpoint's life ends in the conviction the transaction carries -/

/-- The checkpoint environment of the example, with the conviction attestations
read from the reproduced transaction, whose mint field also burns the returned
request's approval. -/
private def witnessEnv (aid : AID) : Checkpoint.Env :=
  {Checkpoint.Examples.env aid with convictionReads :=
    ⟨Attestation.Fixtures.policies, fun ref =>
      if ref == ⟨105 + (aid - 11), 0⟩ then some ⟨advanced.reference, combinedObs.assets⟩ else none⟩}

private theorem registeredStep : SysStep Checkpoint.Examples.p witnessEnv (Sys.init deployment) registered := by
  apply SysStep.register
  exact ⟨11, 1, 42, 5, { dregIn := 3, bIn := 2, poolIn := 5 }, .present live,
    CardanoKeri.Registry.Examples.p, CardanoKeri.Registry.Examples.env, CardanoKeri.Registry.Examples.cfg,
    registrationReceipt, CardanoKeri.Registry.Examples.registration, origin,
    rfl, rfl, Step.register 1 42 5 (by decide), delivered_origin, ⟨by decide, by decide⟩, rfl⟩

private theorem rotatedStep : SysStep Checkpoint.Examples.p witnessEnv registered rotated := by
  apply SysStep.local
  refine ⟨11, .rotate 1 .keep 6, 3, { hunter := some { addr := 6, pool := 1 } },
    .present rotatedLive, ?_, ?_, ?_, rfl⟩
  · intro refund pool equal; cases equal
  · exact Step.rotateKeepPaid 3 1 6 (by decide) (by decide) (by decide)
  · exact ⟨rfl, by decide⟩

private theorem committedStep : SysStep Checkpoint.Examples.p witnessEnv rotated committed := by
  apply SysStep.openCommitment
  exact ⟨commitment, rfl, by decide, rfl⟩

private def pendingAfter : Sys :=
  (committed.set 11 (.terminationPending rotatedLive.hash) none ((witnessEnv 11).convictionSpend 1 1)).retire
    commitment.marker

private abbrev startEdges := [(Sys.init deployment, registered, carrier)]
private abbrev rotationEdges := (registered, rotated, advanced) :: startEdges

private theorem registeredPath :
    CarrierHistory Checkpoint.Examples.p witnessEnv i active 11 startEdges registered foldWorld carrier := by
  have installed : RegistrationEvent Checkpoint.Examples.p witnessEnv (Sys.init deployment) registered :=
    ⟨11, 1, 42, 5, { dregIn := 3, bIn := 2, poolIn := 5 }, .present live,
      rp, Registry.Examples.env, Registry.Examples.cfg, registrationReceipt, Registry.Examples.registration, origin,
      rfl, rfl, Step.register 1 42 5 (by decide), delivered_origin, ⟨by decide, by decide⟩, rfl⟩
  exact .register (.init deployment) installed rfl (origin := origin) rfl (live := live) rfl
    foldTx rfl ⟨rfl,rfl⟩ ⟨rfl,rfl⟩

private theorem rotatedPath :
    CarrierHistory Checkpoint.Examples.p witnessEnv i active 11 rotationEdges rotated advancedWorld advanced := by
  exact .spend registeredPath advanceTx (action := .rotate 1 .keep 6) (now := 3)
    (state := .present rotatedLive) rfl ⟨⟨rfl,rfl⟩, ⟨rfl, _, rfl, rfl, rfl⟩, by intro key h; cases h⟩ ⟨rfl,rfl⟩
    (by intro refund pool equal; cases equal)
    (Step.rotateKeepPaid 3 1 6 (by decide) (by decide) (by decide)) rfl (by decide) rfl
    (by
      intro a
      by_cases h : a = 6
      · subst h; decide
      · have h' : ¬ (6 = a) := fun e => h e.symm
        simp [flowOwed, flowPayments, h'])

/-- The checkpoint's carrier history up to the opening of the commitment: the
pledge transaction leaves the checkpoint's output unspent. -/
private theorem pledgedPath :
    CarrierHistory Checkpoint.Examples.p witnessEnv i active 11 rotationEdges committed pledgeWorld advanced :=
  .retain rotatedPath pledgeTx (by decide) committedStep (by rfl)

/-- The conviction's flow: the checkpoint pays its refund address 42 the held bond (2) and pool (4),
and the convictor 7 its deposit share (4). -/
private def convictionFlow : Checkpoint.Flow :=
  { refund := some { addr := rotatedLive.refundTo, b := rotatedLive.bHeld Checkpoint.Examples.p,
                     pool := rotatedLive.pool },
    convictor := some { addr := 7, dreg := Checkpoint.Examples.p.D } }

/-- The conviction the transaction that pays both refunds carries: the commitment's payee 7 convicts
at slot 6. The checkpoint's refund (6) and the convictor's share (4) are paid by outputs that name
the spent checkpoint, as the spend edge requires (`CarrierHistory.spend`). -/
private def fullConviction : CarriedSpend i fullTx where
  p := Checkpoint.Examples.p
  env := witnessEnv
  token := active
  aid := 11
  edges := rotationEdges
  before := committed
  after := pendingAfter
  old := advanced
  out := convicted
  action := .convict 7 commitment
  now := 6
  flow := convictionFlow
  state := .terminationPending rotatedLive.hash
  past := pledgedPath
  input := rfl
  created := ⟨⟨rfl, rfl⟩, trivial, by intro key h; cases h; exact ⟨rfl, rfl, _, rfl, rfl, rfl⟩⟩
  datum := ⟨rfl, rfl⟩
  ordinary := by intro refund pool equal; cases equal
  executed := Step.convict 6 7 commitment (by decide) (by decide)
  openMarker := by rfl
  writer := rfl
  updated := rfl
  paid := by
    intro a
    by_cases h42 : a = 42
    · subst h42; decide
    · by_cases h7 : a = 7
      · subst h7; decide
      · have h42' : ¬ (42 = a) := fun e => h42 e.symm
        have h7' : ¬ (7 = a) := fun e => h7 e.symm
        simp [flowOwed, flowPayments, convictionFlow, rotatedLive, h42', h7']

/-! ## What the reproduced transaction owes and pays -/

/-- The reproduced transaction owes address 42 twenty-two (the return's 16 and the conviction's
refund of 6) and pays it sixteen, by one output. -/
private theorem reproduced_owed_and_paid :
    owedInTransaction i release combinedObs [convictionFlow] 42 = 22 ∧
    paidToAddress i combinedObs.outputs 42 = 16 := by
  constructor <;> decide

/-- The verdicts of the executable mirror at the reproduced transaction, read as totals paid to the
address by any output: the conviction alone is paid in full, the return alone is paid in full, and
the two together are not. This is the double satisfaction the repayment datum removes: a check that
counts every output paying the address cannot see another check counting the same output. -/
theorem reproduced_step_verdicts :
    ∃ (i : Interpretation) (release : PublishedRelease) (o : Observation) (flow : Checkpoint.Flow),
      composedRefundsPaidB i release {o with actions := []} [flow] = true ∧
      composedRefundsPaidB i release o [] = true ∧
      composedRefundsPaidB i release o [flow] = false :=
  ⟨RefundExample.i, RefundExample.release, combinedObs, convictionFlow,
    by decide, by decide, by decide⟩

/-- **The reproduced transaction is refused.** Pay address 42 once, 16, the larger of what the
conviction (6) and the return (16) owe it, and give the output any repayment datum there is: none,
one naming the request, or one naming the checkpoint. Then the application refuses the return (the
output does not name the request) or the conviction is not paid by outputs that name the
checkpoint, so no carried spend exists (`FlowPaid`). Neither step's payment can be taken from the
other's output. -/
theorem reproduced_transaction_refused :
    ∀ datum ∈ [OutputDatum.empty, .application 801, .application 802],
      ¬ (accepted i aenv rp Checkpoint.Examples.p release (reproducedObs datum) = true ∧
         FlowPaid i (reproducedObs datum).outputs advanced.reference convictionFlow) := by
  intro datum member ⟨ok, paid⟩
  simp only [List.mem_cons, List.not_mem_nil, or_false] at member
  rcases member with rfl | rfl | rfl
  · exact absurd ok (by decide)
  · exact absurd ok (by decide)
  · have owed : flowOwed convictionFlow 42 = 6 := by decide
    have paidNaming : paidToAddressNaming i (reproducedObs (.application 802)).outputs 42
        advanced.reference = 0 := by decide
    have := paid 42
    omega

/-- **The reproduced shape, paid exactly what each step owes, is accepted.** One transaction, in a
world the public registry model reaches, convicts a checkpoint registered and rotated through the
model's steps and returns an expired request, the two sharing the refund address `A`. The
conviction owes `A` its refund (6) and the return owes `A` the request's lovelace less the tip (16);
the transaction pays `A` exactly their sum (22) and nothing more, the conviction's refund in an
output naming the checkpoint and the return's in an output naming the request. The application
accepts the transaction and the composed refund holds. This is the case the double satisfaction
exploited, with each step paid its own amount. -/
theorem reproduced_shape_paid_exactly_is_accepted :
    ∃ (i : Interpretation) (aenv : Application.Env) (rp : Registry.Params)
      (cp : Checkpoint.Params) (release : PublishedRelease) (w w' : CandidateWorld)
      (tx : Transaction w w') (conviction : CarriedSpend i tx) (commit : TrieCommit)
      (A : Checkpoint.Addr) (request : Singular.OutRef) (convictionRefund returnRefund : Nat),
      CandidateReachable i.hash i.code commit release w ∧
      accepted i aenv rp cp release tx.observation = true ∧
      (∃ payee c, conviction.action = .convict payee c) ∧
      tx.observation.actions = [.returnRegistration request] ∧
      0 < convictionRefund ∧ 0 < returnRefund ∧
      flowOwed conviction.flow A = convictionRefund ∧
      returnsOwed i release tx.observation A = returnRefund ∧
      paidToAddressNaming i tx.observation.outputs A conviction.old.reference = convictionRefund ∧
      paidToAddressNaming i tx.observation.outputs A request = returnRefund ∧
      paidToAddress i tx.observation.outputs A = convictionRefund + returnRefund ∧
      ComposedRefundsPaid i release tx.observation [conviction.flow] := by
  refine ⟨RefundExample.i, RefundExample.aenv, RefundExample.rp, Checkpoint.Examples.p,
    RefundExample.release, _, _, fullTx, fullConviction, RefundExample.commit, rotatedLive.refundTo,
    request2.reference, 6, 16, world_reachable, by decide, ⟨7, commitment, rfl⟩, rfl,
    by decide, by decide, by decide, by decide, by decide, by decide, by decide, ?_⟩
  exact composed_refunds_paid (aenv := aenv) (rp := rp) (cp := Checkpoint.Examples.p)
    (release := release) fullTx [fullConviction] (by simp [CarriedSpend.spent, fullConviction])
    (by decide)

/-- **The second request is booked, then returned expired.** The application accepts both
bookings, the second request is unspent in the world the reproduced transaction runs in, the
transaction spends it, names its return, and its validity range starts at the request's process
deadline or later. -/
theorem reproduced_request_booked_then_returned :
    accepted i aenv rp Checkpoint.Examples.p release regObs = true ∧
    accepted i aenv rp Checkpoint.Examples.p release regObs2 = true ∧
    request2 ∈ pledgeWorld.unspent ∧ request2 ∈ combinedTx.observation.inputs ∧
    combinedTx.observation.actions = [.returnRegistration request2.reference] ∧
    data2.processDeadline ≤ combinedTx.observation.interval.lower ∧
    data2.refundAddress = rotatedLive.refundTo := by
  refine ⟨by decide, by decide, by decide, by decide, rfl, by decide, rfl⟩

end CardanoKeri.Application.Custody.RefundExample
