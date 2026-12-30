import CardanoKeri.RefundCompositionProof
import CardanoKeri.ApplicationRotationRefusals
import CardanoKeri.InceptionPrefix
import CardanoKeri.CheckpointLifecycleExamples
import CardanoKeri.CheckpointSuspensionWitnesses
import CardanoKeri.CheckpointSuspensionDatumProofs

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

/-- The claim of the suspension fixture: the claimant at address 42, the refund address of the
example, claims the second rotation of the key-reuse story at slot 2, with a stake of 11. -/
private def claim : Suspension.Claim := ⟨42, Suspension.Scenarios.second, 2, 11⟩

/-- The live record of the suspended checkpoint of the example: refund address 42, a pool of 2. -/
private def settledTip : Live := ⟨2, 1, false, false, 0, 42, 2, false⟩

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
    | 777 => some ⟨11, (State.checkpointLive live).datumFacts⟩
    | 778 => some ⟨11, (State.checkpointLive rotatedLive).datumFacts⟩
    | 779 => some ⟨11, .checkpointConvicted rotatedLive.hash⟩
    | 780 => some ⟨11, .checkpointConvicted ⟨1, 2⟩⟩
    | 790 => some ⟨12, (State.checkpointLive ⟨0, 0, false, false, 1, 42, 0, false⟩).datumFacts⟩
    | _ => none
  addressOf := fun raw => if raw = 4277 then ⟨42, some 77⟩ else ⟨raw, none⟩
  addressOf_plain := by intro raw; by_cases h : raw = 4277 <;> simp [h]
  addressOf_credential := by intro raw; by_cases h : raw = 4277 <;> simp [h]
  ledgerBytes := fun a => match a with
    | ⟨c, none⟩ => if c = 4277 then none else some c
    | ⟨c, some s⟩ => if c = 42 ∧ s = 77 then some 4277 else none
  ledgerBytes_injective := by
    rintro ⟨c, _ | s⟩ ⟨c', _ | s'⟩ bytes h h' <;> grind
  deployedAt := fun c => if c = 111 then some ⟨rid, Registry.Examples.p, Suspension.Scenarios.p⟩ else none
  decodeRepayment := fun raw =>
    if raw == 800 then some origin.carrierRef
    else if raw == 801 then some ⟨103, 0⟩
    else if raw == 802 then some ⟨101, 0⟩
    else if raw == 803 then some ⟨106, 0⟩ else none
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
    · by_cases h702 : raw == 702
      · have : raw = 702 := by simpa using h702
        subst this
        decide
      · simp [h700, h702] at h
  decodeRecorded := fun raw =>
    if raw == 900 then
      some (11, CheckpointSuspensionDatum.datumFacts (.checkpointClaimed Suspension.Scenarios.tip claim))
    else if raw == 901 then
      some (11, CheckpointSuspensionDatum.datumFacts
        (.checkpointSuspended Suspension.Scenarios.tip Suspension.Scenarios.second))
    else if raw == 902 then
      some (11, CheckpointSuspensionDatum.datumFacts
        (.checkpointSuspended settledTip Suspension.Scenarios.second))
    else none
  requestNotRecorded := by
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
/-- The claimed checkpoint of the suspension fixture: it holds the freeze bond (5), the stake (11)
and 1 more, under the datum that records the claim (900). -/
private def claimedOut : ObservedOutput := ⟨⟨106, 0⟩, 111, 17, .application 900, [], none⟩
/-- The checkpoint the settlement leaves, suspended (901). -/
private def suspendedOut : ObservedOutput := ⟨⟨107, 0⟩, 111, 1, .application 901, [], none⟩
/-- A suspended checkpoint holding the identifier's token: the minimum ADA 4, the deposit 100 and
the pool 2 under the datum that records it (902). -/
private def suspendedTipOut : ObservedOutput := ⟨⟨106, 0⟩, 111, 106, .application 902, [(active, 1)], none⟩

private def observation (ins outs : List ObservedOutput) (mint : List (Singular.TokenId × Int))
    (redeemers : Nat)
    (actions : List Application.Action := []) (references : List ObservedOutput := [])
    (invoked : List Nat := []) (interval : Singular.Interval := ⟨2, 3⟩) (donation := 0) :
    Observation :=
  { assets := ⟨ins.map (·.reference), outs.map (fun o => ⟨o.assets⟩), mint, invoked⟩,
    inputs := ins, outputs := outs, referenceInputs := references.map (·.reference),
    referenceOutputs := references, interval, donation, redeemers, actions }

private def seedOut := cash 90 0 42 4
private def funds := cash 91 0 42 18
private def funds2 := cash 94 0 42 18
private def pledgeFunds := cash 92 0 7 1
/-- The funds the suspended checkpoint's output takes, beside the lovelace of the checkpoint. -/
private def suspensionFunds := cash 95 0 42 94
private def openObs := observation (redeemers := 2) [seedOut] [genesisState, record, locatorOut]
  [(rid, 1), (locatorToken, 1), (configurationAsset i release rid, 1)]
  [.createConfiguration seed 1] [] [8]
private def regObs := observation (redeemers := 3) [funds]
  [request, {cash 100 1 42 1 with assets := [(bookingAttestation, 1)]}]
  [(approval, 1), (bookingAttestation, 1)] [.bookRegistration 0]
  [record] [approval.policy, aenv.bookingPolicy.id] ⟨0, 1⟩
/-- The booking of the second request: the same shape as the first, its own
approval and booking attestation. -/
private def regObs2 := observation (redeemers := 3) [funds2]
  [request2, {cash 101 1 42 1 with assets := [(bookingAttestation2, 1)]}]
  [(approval2, 1), (bookingAttestation2, 1)] [.bookRegistration 0]
  [record] [approval2.policy, aenv.bookingPolicy.id] ⟨0, 1⟩

#guard accepted i aenv rp Checkpoint.Examples.p release openObs
#guard accepted i aenv rp Checkpoint.Examples.p release regObs
#guard accepted i aenv rp Checkpoint.Examples.p release regObs2

private def foldObs : FoldObservation :=
  let ins := [request, genesisState]
  let outs := [registry1.state, carrier, cash 102 2 6 1]
  let view := (observation ins outs [(approval, -1), (active, 1)] (redeemers := 4)).assets
  ⟨registry0, registry1, view, ins, outs, [.register request.reference 11 1 14], [], ⟨2, 3⟩, 0, 2⟩
private def advanceAsset :=
  Attestation.Fixtures.advancePolicy.asset (.spend (.advance 0) carrier.credential carrier.reference)
private def advanceObs := observation (redeemers := 3) [carrier] [advanced, {cash 103 1 6 1 with datum := .application 800, assets := [(advanceAsset, 1)]}]
  [(advanceAsset, 1)] (invoked := [advanceAsset.policy])
private def pledgeOut := cash 104 0 7 1
private def pledgeObs := observation (redeemers := 1) [pledgeFunds] [pledgeOut] [] (interval := ⟨3, 4⟩)
private def convictionMint := Attestation.Fixtures.convictionMint advanced.reference

/-- **The reproduced transaction.** It spends the rotated checkpoint (13) with
the opener's pledge (1) and the expired second request (17); it returns the
request to its refund address 42 with one output of 16, the larger of what the
conviction (6) and the return (16) owe it; the convictor's payee 7 receives its
deposit share and the attestations; the checkpoint's convicted output stays; the
rest, 7, is the submitter's change. The return burns the request's approval, so
the mint carries the two conviction attestations and that burn. -/
private def reproducedObs (datum : OutputDatum) :=
  observation (redeemers := 7) [advanced, pledgeOut, request2]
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
  observation (redeemers := 7) [advanced, pledgeOut, request2]
    [convicted, {cash 105 1 42 16 with datum := .application 802},
     {cash 105 2 7 4 with datum := .application 801, assets := convictionMint.map fun entry => (entry.1, 1)},
     {cash 105 3 42 6 with datum := .application 801}]
    (convictionMint ++ [(approval2, -1)]) [.returnRegistration request2.reference] [record]
    [52, 53, approval2.policy] ⟨6, 7⟩

private def advanceWorld (w : CandidateWorld) (o : Observation) : CandidateWorld :=
  {w with unspent := w.unspent.filter (fun x => !o.assets.spent.contains x.reference) ++ o.outputs,
          spentReferences := w.spentReferences ++ o.assets.spent}
private def initWorld : CandidateWorld :=
  ⟨[], [seedOut, funds, funds2, pledgeFunds, suspensionFunds], [], [], []⟩
private def genesisWorld := {advanceWorld initWorld openObs with
  registries := [registry0]
  domain := [.state seed release.applicationPolicy, .locator rid]
  genesisLog := [⟨seed, release.applicationPolicy, openObs.assets, openObs.outputs⟩]}
private def requestWorld := advanceWorld genesisWorld regObs
private def request2World := advanceWorld requestWorld regObs2
private def foldedObs := adapted foldObs record 2 4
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

/-! ## The payments of a settlement beside those of a return -/

/-- The observation of a transaction that settles the claim and returns the second request, and
pays address 42 once, 16, the larger of what the two steps owe it, in one output carrying `datum`.
The rest, 16, is the submitter's change. -/
private def sharedSettlementObs (datum : OutputDatum) :=
  observation (redeemers := 3) [claimedOut, request2]
    [suspendedOut, {cash 107 1 42 16 with datum := datum}, cash 107 2 5 16]
    [(approval2, -1)] [.returnRegistration request2.reference] [record] [approval2.policy] ⟨6, 7⟩

/-- The same two steps, each paid in an output of its own: the return's 16 by an output naming the
request (802), always; the settlement's 16 by an output carrying `datum`. The lovelace left over
(1) is the fee. -/
private def settlementObs (datum : OutputDatum) :=
  observation (redeemers := 3) [claimedOut, request2]
    [suspendedOut, {cash 107 1 42 16 with datum := datum},
     {cash 107 2 42 16 with datum := .application 802}]
    [(approval2, -1)] [.returnRegistration request2.reference] [record] [approval2.policy] ⟨6, 7⟩

/-- **Both steps paid exactly.** The settlement's 16 is paid by an output naming the claimed
checkpoint (803) and the return's 16 by an output naming the request (802). Only the payments are
exact: with three redeemers this is not a carried settlement, which asks for one
(`settlement_with_another_number_of_redeemers_refused`). -/
private def paidSettlementObs := settlementObs (.application 803)

#guard !accepted i aenv rp Checkpoint.Examples.p release (sharedSettlementObs .empty)
#guard accepted i aenv rp Checkpoint.Examples.p release (settlementObs .empty)
#guard accepted i aenv rp Checkpoint.Examples.p release paidSettlementObs

/-! ## The conviction of a suspended checkpoint beside a return -/

private def suspendedObs := observation (redeemers := 1) [advanced, suspensionFunds] [suspendedTipOut] []
private def suspendedWorld := advanceWorld pledgeWorld suspendedObs
/-- A ledger step from the world the pledge leaves to one that holds a suspended checkpoint: it spends
the checkpoint (13) and funds (94) and creates the output (106) with the token; the rest, 1, is the
fee. It is a ledger step only: none of the premises of a suspension or of its settlement is stated
of it. -/
private def suspendedTx : Transaction pledgeWorld suspendedWorld :=
  ⟨106, suspendedObs, 1, by constructor <;> first | rfl | decide⟩

private def suspendedConvictionMint := Attestation.Fixtures.convictionMint suspendedTipOut.reference

/-- The observation of a transaction that convicts the suspended checkpoint and returns the expired
second request: the request is paid its 16 by an output naming it (802), the checkpoint's refund
address its pool 2 by an output naming the checkpoint (803), the convictor's payee 7 its deposit
share 100 by another; the convicted output stays. The number of redeemers is that of the conviction
and of the return together. -/
private def suspendedConvictionObs :=
  observation (redeemers := 7) [suspendedTipOut, pledgeOut, request2]
    [⟨⟨107, 0⟩, 111, 4, .application 780, [(active, 1)], none⟩,
     {cash 107 1 42 16 with datum := .application 802},
     {cash 107 2 42 2 with datum := .application 803},
     {cash 107 3 7 100 with datum := .application 803, assets := suspendedConvictionMint.map fun entry => (entry.1, 1)}]
    (suspendedConvictionMint ++ [(approval2, -1)]) [.returnRegistration request2.reference] [record]
    [52, 53, approval2.policy] ⟨6, 7⟩

private def convictedWorld := advanceWorld suspendedWorld suspendedConvictionObs
private def suspendedConvictionTx : Transaction suspendedWorld convictedWorld :=
  ⟨107, suspendedConvictionObs, 2, by constructor <;> first | rfl | decide⟩

#guard accepted i aenv rp Checkpoint.Examples.p release suspendedConvictionObs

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
    simp [seedOut, funds, funds2, pledgeFunds, suspensionFunds, cash, assetSupport])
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
  exact ⟨11, 1, 42, 5, { dregIn := 3, bIn := 2, poolIn := 5 }, .checkpointLive live,
    CardanoKeri.Registry.Examples.p, CardanoKeri.Registry.Examples.env, CardanoKeri.Registry.Examples.cfg,
    registrationReceipt, CardanoKeri.Registry.Examples.registration, origin,
    rfl, rfl, Step.register 1 42 5 (by decide), delivered_origin, ⟨by decide, by decide⟩, rfl⟩

private theorem rotatedStep : SysStep Checkpoint.Examples.p witnessEnv registered rotated := by
  apply SysStep.local
  refine ⟨11, .rotate 1 .keep 6, 3, { hunter := some { addr := 6, pool := 1 } },
    .checkpointLive rotatedLive, ?_, ?_, ?_, rfl⟩
  · intro refund pool equal; cases equal
  · exact Step.rotateKeepPaid 3 1 6 (by decide) (by decide) (by decide)
  · exact ⟨rfl, by decide⟩

private theorem committedStep : SysStep Checkpoint.Examples.p witnessEnv rotated committed := by
  apply SysStep.openCommitment
  exact ⟨commitment, rfl, by decide, rfl⟩

private def convictedAfter : Sys :=
  (committed.set 11 (.checkpointConvicted rotatedLive.hash) none ((witnessEnv 11).convictionSpend 1 1)).retire
    commitment.marker

private abbrev startEdges := [(Sys.init deployment, registered, carrier)]
private abbrev rotationEdges := (registered, rotated, advanced) :: startEdges

private theorem registeredPath :
    CarrierHistory Checkpoint.Examples.p witnessEnv i active 11 startEdges registered foldWorld carrier := by
  have installed : RegistrationEvent Checkpoint.Examples.p witnessEnv (Sys.init deployment) registered :=
    ⟨11, 1, 42, 5, { dregIn := 3, bIn := 2, poolIn := 5 }, .checkpointLive live,
      rp, Registry.Examples.env, Registry.Examples.cfg, registrationReceipt, Registry.Examples.registration, origin,
      rfl, rfl, Step.register 1 42 5 (by decide), delivered_origin, ⟨by decide, by decide⟩, rfl⟩
  exact .register (.init deployment) installed rfl (origin := origin) rfl (live := live) rfl
    foldTx rfl ⟨rfl,rfl⟩ ⟨rfl,rfl⟩

private theorem rotatedPath :
    CarrierHistory Checkpoint.Examples.p witnessEnv i active 11 rotationEdges rotated advancedWorld advanced := by
  exact .spend registeredPath advanceTx (action := .rotate 1 .keep 6) (now := 3)
    (state := .checkpointLive rotatedLive)
    { input := rfl
      created := ⟨⟨rfl,rfl⟩, ⟨rfl, _, rfl, rfl, rfl, rfl⟩, by intro key h; cases h⟩
      datum := ⟨rfl,rfl⟩
      ordinary := by intro refund pool equal; cases equal
      executed := Step.rotateKeepPaid 3 1 6 (by decide) (by decide) (by decide)
      openMarker := rfl
      writer := by decide
      updated := rfl
      paid := by
        intro a
        by_cases h : a = 6
        · subst h; decide
        · have h' : ¬ (6 = a) := fun e => h e.symm
          simp [flowOwed, flowPayments, h']
      spentDeployed := fun _ => ⟨_, rfl⟩
      spentUnstaked := fun _ => rfl
      atScript := fun _ _ => by decide
      holdsState := fun _ => ⟨origin, rfl, by decide⟩
      noMint := fun _ => by decide
      tokenHolder := fun _ _ h => by cases h
      scriptInput := fun _ h => by cases h
      scriptOutput := fun _ h => by cases h }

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
  after := convictedAfter
  old := advanced
  out := convicted
  action := .convict 7 commitment
  now := 6
  flow := convictionFlow
  state := .checkpointConvicted rotatedLive.hash
  past := pledgedPath
  edge :=
    { input := rfl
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
      spentDeployed := fun _ => ⟨_, rfl⟩
      spentUnstaked := fun _ => rfl
      atScript := fun _ _ => by decide
      holdsState := fun _ => ⟨origin, rfl, by decide⟩
      noMint := fun _ => by decide
      tokenHolder := fun _ _ _ => by decide
      scriptInput := fun _ h => by cases h
      scriptOutput := fun _ h => by cases h }

/-! ## What the reproduced transaction owes and pays -/

/-- The reproduced transaction owes address 42 twenty-two (the return's 16 and the conviction's
refund of 6) and pays it sixteen, by one output. -/
private theorem reproduced_owed_and_paid :
    owedInTransaction i release combinedObs [{ base := convictionFlow }] 42 = 22 ∧
    paidToAddress i combinedObs.outputs 42 = 16 := by
  constructor <;> decide

/-- The verdicts of the executable mirror at the reproduced transaction, read as totals paid to the
address by any output: the conviction alone is paid in full, the return alone is paid in full, and
the two together are not. This is the double satisfaction the repayment datum removes: a check that
counts every output paying the address cannot see another check counting the same output. -/
theorem reproduced_step_verdicts :
    ∃ (i : Interpretation) (release : PublishedRelease) (o : Observation) (flow : Checkpoint.Flow),
      composedRefundsPaidB i release {o with actions := []} [{ base := flow }] = true ∧
      composedRefundsPaidB i release o [] = true ∧
      composedRefundsPaidB i release o [{ base := flow }] = false :=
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
      ComposedRefundsPaid i release tx.observation [conviction.step] := by
  refine ⟨RefundExample.i, RefundExample.aenv, RefundExample.rp, Checkpoint.Examples.p,
    RefundExample.release, _, _, fullTx, fullConviction, RefundExample.commit, rotatedLive.refundTo,
    request2.reference, 6, 16, world_reachable, by decide, ⟨7, commitment, rfl⟩, rfl,
    by decide, by decide, by decide, by decide, by decide, by decide, by decide, ?_⟩
  simpa [CarriedSpend.step] using composed_refunds_paid (aenv := aenv) (rp := rp)
    (cp := Checkpoint.Examples.p) (release := release) fullTx [fullConviction] []
    (by simp [CarriedSpend.spent, fullConviction]) (by decide)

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


/-! ## The suspended machine's payments, tagged

The claim is the key-reuse story's (`Suspension.Witnesses`), opened by the claimant at address 42:
the machine reaches `.claimed tip claim` by its own history, and its settlement at slot 6 pays the
claimant the freeze bond and the stake. -/

/-- What the settlement of the claim pays: the freeze bond to the claimant as hunter, and the stake
back to the claimant. -/
private def settleFlow : Suspension.SFlow :=
  { base := { hunter := some { addr := 42, b := 5 } }, stakeOut := some (42, 11) }

/-- Given the claim the key-reuse story opens at slot 2, when anyone settles it at slot 6, then it
pays the claimant the freeze bond and the stake and the checkpoint is suspended. -/
private theorem settlement_is_the_machines_step :
    Suspension.Reachable Suspension.Scenarios.p Suspension.Witnesses.reuse
      (.checkpointClaimed Suspension.Scenarios.tip claim) ∧
    Suspension.stepFn Suspension.Scenarios.p Suspension.Witnesses.reuse .settle 6
        (.checkpointClaimed Suspension.Scenarios.tip claim) =
      some (settleFlow, .checkpointSuspended Suspension.Scenarios.tip Suspension.Scenarios.second) :=
  ⟨⟨Suspension.Scenarios.booked ++ [(2, .suspend Suspension.Scenarios.second 42)], by decide⟩,
    by decide⟩

/-- What the conviction of a claimed checkpoint pays: the ordinary conviction's refund to the
registered address and deposit share to the convictor, and the claimant's stake back (`stakeOut`). -/
private def stakeReturnFlow : Suspension.SFlow :=
  ⟨Suspension.Scenarios.convictionPays, 0, some (4, 11), 0⟩

/-- Given a checkpoint claimed after a rotation (the machine's own `emptyClaim` story), when a
duplicity conviction arrives at slot 5, then it pays the ordinary conviction's payments and returns
the stake to the claimant. -/
private theorem stake_return_is_the_machines_step :
    ∃ s, Suspension.Reachable Suspension.Scenarios.p Suspension.Scenarios.healthy.read s ∧
      ∃ next, Suspension.stepFn Suspension.Scenarios.p Suspension.Scenarios.healthy.read
        (Suspension.Scenarios.convictAt 5).2 5 s = some (stakeReturnFlow, next) :=
  ⟨.checkpointClaimed Suspension.Scenarios.moved ⟨4, Suspension.Scenarios.second, 2, 11⟩,
    ⟨Suspension.Scenarios.emptyClaim, by decide⟩,
    .base (.checkpointConvicted Suspension.Scenarios.moved.hash), by decide⟩

/-- **A settlement paid by an untagged output is refused.** One output naming the request pays the
return its full 16, so the application accepts the transaction; in the third case the settlement's
output names the request too, and the application counts 32. The settlement's 16 is paid by an
output that carries no repayment datum, or one naming another output (801), or one naming the
request (802): none names the claimed checkpoint, so the settlement is not paid by outputs naming
the checkpoint (`SFlowPaid`). Of the two payments only the settlement's is short. The number of
redeemers is another check, stated by `settlement_with_another_number_of_redeemers_refused`; this
theorem says nothing about it. -/
theorem settlement_untagged_refused :
    ∀ datum ∈ [OutputDatum.empty, .application 801, .application 802],
      accepted i aenv rp Checkpoint.Examples.p release (settlementObs datum) = true ∧
      ¬ SFlowPaid i (settlementObs datum).outputs claimedOut.reference settleFlow := by
  intro datum member
  simp only [List.mem_cons, List.not_mem_nil, or_false] at member
  have owed : sflowOwed settleFlow 42 = 16 := by decide
  rcases member with rfl | rfl | rfl
  · refine ⟨by decide, fun paid => ?_⟩
    have paidNaming : paidToAddressNaming i (settlementObs .empty).outputs 42
        claimedOut.reference = 0 := by decide
    have := paid 42
    omega
  · refine ⟨by decide, fun paid => ?_⟩
    have paidNaming : paidToAddressNaming i (settlementObs (.application 801)).outputs 42
        claimedOut.reference = 0 := by decide
    have := paid 42
    omega
  · refine ⟨by decide, fun paid => ?_⟩
    have paidNaming : paidToAddressNaming i (settlementObs (.application 802)).outputs 42
        claimedOut.reference = 0 := by decide
    have := paid 42
    omega

/-- **One output cannot pay a settlement and a return.** The transaction pays address 42 once, 16,
the larger of what the settlement and the return owe it, in one output, whatever repayment datum it
carries: none, one naming the claimed checkpoint (803) or one naming the request (802). Then the
application refuses the return (the output does not name the request) or the settlement is not paid
by outputs that name the checkpoint (`SFlowPaid`). Neither step's payment can be taken from the
other's output. -/
theorem settlement_and_return_sharing_one_output_refused :
    ∀ datum ∈ [OutputDatum.empty, .application 802, .application 803],
      ¬ (accepted i aenv rp Checkpoint.Examples.p release (sharedSettlementObs datum) = true ∧
         SFlowPaid i (sharedSettlementObs datum).outputs claimedOut.reference settleFlow) := by
  intro datum member ⟨ok, paid⟩
  simp only [List.mem_cons, List.not_mem_nil, or_false] at member
  rcases member with rfl | rfl | rfl
  · exact absurd ok (by decide)
  · have owed : sflowOwed settleFlow 42 = 16 := by decide
    have paidNaming : paidToAddressNaming i (sharedSettlementObs (.application 802)).outputs 42
        claimedOut.reference = 0 := by decide
    have := paid 42
    omega
  · exact absurd ok (by decide)

/-- **The fixture's recorded datums are the model's reader's.** The claimed checkpoint of the
fixture reads, from its datum, as the datum facts of the claimed state (the pool is held in the
value): exactly what `CheckpointSuspensionDatum.decodeRecorded` returns on the datum the model
writes for that state, for any key material. The fixture's checkpoint is funded (`Scenarios.tip`
holds a pool of 2), and its spend is inside the guarantee. -/
theorem recorded_fixture_is_the_models_reader (k : CardanoKeri.CheckpointDatum.KeyMaterial) :
    ∃ d, CheckpointSuspensionDatum.suspensionDatum 11 k
        (.checkpointClaimed Suspension.Scenarios.tip claim) = some d ∧
      CheckpointSuspensionDatum.decodeRecorded d = i.decodeRecorded 900 ∧
      Suspension.Scenarios.tip.pool ≠ 0 := by
  refine ⟨_, rfl, CheckpointSuspensionDatum.writtenDecodes_holds 11 k _ _ rfl, by decide⟩

/-- **A stake return paid by an untagged output is refused.** Every payment of the conviction of a
claimed checkpoint is made by an output naming the checkpoint (803) except the claimant's stake
(11 to address 4), which an output carrying no repayment datum, or one naming the request (802),
pays. Then the conviction is not paid by outputs that name the checkpoint (`SFlowPaid`). The
control: the same payments with the stake in an output naming the checkpoint are paid. -/
theorem stake_return_untagged_refused :
    (∀ datum ∈ [OutputDatum.empty, .application 802],
      ¬ SFlowPaid i
        [{cash 108 0 6 5 with datum := .application 803},
         {cash 108 1 7 100 with datum := .application 803},
         {cash 108 2 4 11 with datum := datum}] claimedOut.reference stakeReturnFlow) ∧
    SFlowPaid i
      [{cash 108 0 6 5 with datum := .application 803},
       {cash 108 1 7 100 with datum := .application 803},
       {cash 108 2 4 11 with datum := .application 803}] claimedOut.reference stakeReturnFlow := by
  constructor
  · intro datum member paid
    simp only [List.mem_cons, List.not_mem_nil, or_false] at member
    rcases member with rfl | rfl
    · have owed : sflowOwed stakeReturnFlow 4 = 11 := by decide
      have paidNaming : paidToAddressNaming i
          [{cash 108 0 6 5 with datum := .application 803},
           {cash 108 1 7 100 with datum := .application 803},
           {cash 108 2 4 11 with datum := .empty}] 4 claimedOut.reference = 0 := by decide
      have := paid 4
      omega
    · have owed : sflowOwed stakeReturnFlow 4 = 11 := by decide
      have paidNaming : paidToAddressNaming i
          [{cash 108 0 6 5 with datum := .application 803},
           {cash 108 1 7 100 with datum := .application 803},
           {cash 108 2 4 11 with datum := .application 802}] 4 claimedOut.reference = 0 := by decide
      have := paid 4
      omega
  · intro a
    by_cases h6 : a = 6
    · subst h6; decide
    · by_cases h7 : a = 7
      · subst h7; decide
      · by_cases h4 : a = 4
        · subst h4; decide
        · have h6' : ¬ (6 = a) := fun e => h6 e.symm
          have h7' : ¬ (7 = a) := fun e => h7 e.symm
          have h4' : ¬ (4 = a) := fun e => h4 e.symm
          simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo, stakeReturnFlow,
            Suspension.Scenarios.convictionPays, h6', h7', h4']

/-- What the conviction of the suspended checkpoint pays: its pool to the refund address and the
deposit to the convictor. A suspended checkpoint holds no freeze bond. -/
private def suspendedConvictionFlow : Suspension.SFlow :=
  { base := { refund := some { addr := 42, pool := 2 }, convictor := some { addr := 7, dreg := 100 } } }

/-- Given a suspended checkpoint the machine reaches by its own history, when a duplicity conviction
arrives at slot 6, then it pays the pool to the refund address and the deposit to the convictor, and
the checkpoint is convicted. -/
private theorem suspended_conviction_is_the_machines_step :
    Suspension.Reachable Suspension.Scenarios.p Suspension.Scenarios.healthy.read
      (.checkpointSuspended settledTip Suspension.Scenarios.second) ∧
    Suspension.stepFn Suspension.Scenarios.p Suspension.Scenarios.healthy.read
        (.base (.convict 7 Suspension.Scenarios.conviction)) 6
        (.checkpointSuspended settledTip Suspension.Scenarios.second) =
      some (suspendedConvictionFlow, .base (.checkpointConvicted ⟨1, 2⟩)) :=
  ⟨⟨[(0, .base (.register 42 4)), (1, .base (.rotate 2 .keep 2)),
      (2, .suspend Suspension.Scenarios.second 42), (5, .settle)], by decide⟩,
    by decide⟩

/-- The conviction the composed transaction carries: its refund, 2, is made by the output naming the
checkpoint. -/
private def suspendedConviction : CarriedSuspension i suspendedConvictionTx where
  p := Suspension.Scenarios.p
  e := Suspension.Scenarios.healthy.read
  aid := 11
  before := .checkpointSuspended settledTip Suspension.Scenarios.second
  old := suspendedTipOut
  action := .base (.convict 7 Suspension.Scenarios.conviction)
  now := 6
  flow := suspendedConvictionFlow
  after := .base (.checkpointConvicted ⟨1, 2⟩)
  past := suspended_conviction_is_the_machines_step.1
  input := rfl
  datum := ⟨902, rfl, rfl⟩
  executed := suspended_conviction_is_the_machines_step.2
  successorIndex := 0
  attested := fun _ _ h => by cases h
  redeemers := fun _ h => by cases h
  token := active
  rp := Registry.Examples.p
  registry := rid
  spentDeployed := fun _ => rfl
  spentUnstaked := fun _ => rfl
  tokenNamed := fun _ => ⟨rfl, fun h => by simp [Suspension.SAction.advances] at h⟩
  spentHolds := fun h => by simp [Suspension.SAction.advances] at h
  noMint := fun _ => by decide
  successor := fun _ => ⟨⟨⟨107, 0⟩, 111, 4, .application 780, [(active, 1)], none⟩, ⟨by decide, by decide⟩,
    ⟨by decide, by decide⟩, fun _ => rfl, fun _ => ⟨rfl, rfl⟩, ⟨by decide, by decide⟩,
    (fun _ _ _ => by decide), (fun _ h => by cases h)⟩
  scriptInput := fun _ h => by cases h
  donation := fun _ _ h => by cases h
  paid := by
    intro a
    by_cases h42 : a = 42
    · subst h42; decide
    by_cases h7 : a = 7
    · subst h7; decide
    have h42' : ¬ (42 = a) := fun e => h42 e.symm
    have h7' : ¬ (7 = a) := fun e => h7 e.symm
    simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo, suspendedConvictionFlow,
      h42', h7']

/-! ## The earlier refutation, the successor and what it holds

The claimed checkpoint of the example holds the minimum ADA 4, the deposit 100, the freeze bond 5, the pool 2
and the claim's stake 11: 122. Refuted by the first rotation, paid the premium, it becomes the moved checkpoint
holding the minimum ADA 4, the deposit 100, the freeze bond 5 and the pool 0: 109. The refuter is paid by the
output naming the claimed checkpoint (6 at address 42) and the treasury donation is 7. -/
namespace EarlierRefutation

open Checkpoint.Suspension.Scenarios (moved)

private abbrev movedState := State.checkpointLive moved
private abbrev terms := Suspension.Scenarios.p.base

/-- The interpretation that reads datum 778 as the moved checkpoint and takes the release's terms from the
example registry. -/
private def reader : Interpretation :=
  { i with
    economicsOf := fun _ => ⟨rp, terms⟩
    decodeCheckpoint := fun raw => if raw = 778 then some ⟨11, movedState.datumFacts⟩ else i.decodeCheckpoint raw
    requestNotCheckpoint := by
      intro raw h
      by_cases eq : raw = 778
      · subst raw; exact absurd rfl h
      · simpa [eq] using i.requestNotCheckpoint raw h
    repaymentDisjoint := by
      intro raw h
      by_cases eq : raw = 778
      · subst raw; exact absurd rfl h
      · simpa [eq] using i.repaymentDisjoint raw h }

/-- The claimed checkpoint holding 122 and the token. -/
private def prior : ObservedOutput :=
  { claimedOut with lovelace := 122, assets := [(active, 1)] }
private def initial : CandidateWorld := ⟨[], [prior], [], [], []⟩

/-- The witness environment, its advance attestation read from the spend of the claimed checkpoint
by the first rotation, the successor at output 0. -/
private def attesting : Suspension.SEnv :=
  { Suspension.Witnesses.reuse with env := { Suspension.Witnesses.reuse.env with
      advanceReads := Attestation.Fixtures.advances 0 (fun e sn next => (e, sn, next) == (0, 0, 2))
        (fun _ => prior.reference) } }

/-- That attestation, minted by the refutation's transaction. -/
private def attestationAsset :=
  Attestation.Fixtures.advancePolicy.asset (.spend (.advance 0) prior.credential prior.reference)

private theorem attesting_claimed :
    Suspension.Reachable Suspension.Scenarios.p attesting (.checkpointClaimed Suspension.Scenarios.tip claim) :=
  ⟨Suspension.Scenarios.booked ++ [(2, .suspend Suspension.Scenarios.second 42)], by decide⟩

/-- The successor with credential `c` and `n` lovelace. -/
private def nextOut (c n : Nat) : ObservedOutput :=
  ⟨⟨107, 0⟩, c, n, .application 778, [(active, 1)], none⟩

/-- The refutation's transaction: the successor first, the refuter's payment naming the spent checkpoint,
and the change to the payer when the successor holds less than 109. -/
private def txnView (c n : Nat) := observation (redeemers := 3) [prior]
  ([nextOut c n, {cash 107 1 42 6 with datum := .application 803, assets := [(attestationAsset, 1)]}] ++
    if n < 109 then [cash 107 2 5 (109 - n)] else [])
  [(attestationAsset, 1)] (invoked := [attestationAsset.policy]) (interval := ⟨6, 7⟩) (donation := 7)
private def wall (c n : Nat) := advanceWorld initial (txnView c n)

private def carries (c n : Nat) (ledger : ValidLedger initial (wall c n) (txnView c n))
    (enough : 6 ≤ paidToAddressNaming reader (txnView c n).outputs 42 prior.reference)
    (successor : Suspension.SAction.advances (.refuteEarlier Suspension.Scenarios.first 42) = true →
      reader.deployedAt prior.credential = some ⟨rid, rp, Suspension.Scenarios.p⟩ ∧
      active = activeAsset reader.hash reader.code rid (reader.keyOf 11) ∧ quantity prior active = 1 ∧
      SpentHoldsItsState Suspension.Scenarios.p rp (.checkpointClaimed Suspension.Scenarios.tip claim) prior ∧
      ∃ out, (⟨107, txnView c n, 0, ledger⟩ : Transaction initial (wall c n)).creates out ∧
        Carries reader active 11 out (Suspension.SState.base (.checkpointLive moved)).withoutClaim ∧
        SuccessorAtScript prior out ∧
        SuccessorHoldsItsState terms rp active (Suspension.SState.base (.checkpointLive moved)).withoutClaim out ∧
        out.reference.index = 0) :
    CarriedSuspension reader (show Transaction initial (wall c n) from ⟨107, txnView c n, 0, ledger⟩) where
  p := Suspension.Scenarios.p
  e := attesting
  aid := 11
  before := .checkpointClaimed Suspension.Scenarios.tip claim
  old := prior
  action := .refuteEarlier Suspension.Scenarios.first 42
  now := 6
  flow := Suspension.Witnesses.refutedFlow 42
  after := .base (.checkpointLive moved)
  past := attesting_claimed
  input := rfl
  datum := ⟨900, rfl, rfl⟩
  executed := by decide
  successorIndex := 0
  attested := fun _ _ h => by cases h; exact ⟨rfl, _, rfl, rfl, rfl, rfl⟩
  redeemers := fun _ h => by cases h; rfl
  token := active
  rp := rp
  registry := rid
  paid := by
    intro a
    by_cases h : a = 42
    · subst a
      exact enough
    · have h' : ¬ (42 = a) := fun e => h e.symm
      simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo,
            Suspension.Witnesses.refutedFlow, h']
  spentDeployed := fun _ => (successor rfl).1
  spentUnstaked := fun _ => rfl
  tokenNamed := fun _ => ⟨(successor rfl).2.1, fun _ => (successor rfl).2.2.1⟩
  spentHolds := fun _ => (successor rfl).2.2.2.1
  noMint := fun _ => rfl
  successor := fun _ => by
    obtain ⟨out, created, carried, atScript, value, first⟩ := (successor rfl).2.2.2.2
    exact ⟨out, created, carried, fun _ => first, fun _ => atScript, value, (fun _ _ h => by cases h),
      (fun _ h => by cases h)⟩
  scriptInput := fun _ h => by cases h
  donation := fun _ _ _ _ => rfl

/-- Given the claimed checkpoint refuted by the first rotation, when the successor is at the script holding
109 lovelace and the token, then a transaction carries the step: the guards refuse faulty successors, not
this one. -/
theorem honest_earlier_refutation_is_carried :
    ∃ (tx : Transaction initial (wall 111 109)) (s : CarriedSuspension reader tx),
      s.action = .refuteEarlier Suspension.Scenarios.first 42 ∧ s.old = prior ∧
      s.after = .base movedState ∧ tx.creates (nextOut 111 109) := by
  have good : ValidLedger initial (wall 111 109) (txnView 111 109) := by
    constructor <;> first | rfl | decide
  exact ⟨_, carries 111 109 good (by decide)
      (fun _ => ⟨rfl, rfl, by decide, by decide, nextOut 111 109, ⟨rfl, rfl⟩, ⟨rfl, rfl⟩, by decide, by decide, rfl⟩),
    rfl, rfl, rfl, ⟨rfl, rfl⟩⟩

/-- Given the same refutation whose successor is at a key address, when its transaction is carried, then
there is none: no output of the transaction is at the script of the spent checkpoint. -/
theorem earlier_refutation_to_a_key_address_is_not_carried :
    ¬ ∃ (tx : Transaction initial (wall 6 109)) (s : CarriedSuspension reader tx),
      s.action = .refuteEarlier Suspension.Scenarios.first 42 ∧ s.old = prior ∧
      s.after = .base movedState ∧ tx.observation.outputs = (txnView 6 109).outputs := by
  rintro ⟨tx, s, hact, hold, hafter, hout⟩
  have adv : s.action.advances = true := by rw [hact]; rfl
  refine Custody.RotationRefusals.earlier_refutation_off_the_script_refused s adv fun x hx => ?_
  rw [hout] at hx
  rw [hold]
  revert x
  decide

/-- Given the same refutation whose successor holds one lovelace, when its transaction is carried, then
there is none: no output of the transaction holds the lovelace of the moved checkpoint and the token alone. -/
theorem earlier_refutation_holding_one_lovelace_is_not_carried :
    ¬ ∃ (tx : Transaction initial (wall 111 1)) (s : CarriedSuspension reader tx),
      s.action = .refuteEarlier Suspension.Scenarios.first 42 ∧ s.old = prior ∧
      s.after = .base movedState ∧ tx.observation.outputs = (txnView 111 1).outputs := by
  rintro ⟨tx, s, hact, hold, hafter, hout⟩
  have adv : s.action.advances = true := by rw [hact]; rfl
  obtain ⟨d, hd, hreg, hrp, hp⟩ := Custody.RotationRefusals.advance_runs_under_its_deployment s adv
  have hc : reader.deployedAt s.old.credential =
      some ⟨rid, Registry.Examples.p, Suspension.Scenarios.p⟩ := by rw [hold]; rfl
  rw [hc] at hd
  cases hd
  obtain ⟨htok, -⟩ := Custody.RotationRefusals.advance_token_is_the_identifiers s adv
  obtain ⟨raw, hraw, hdec⟩ := s.datum
  rw [hold] at hraw
  have h900 : raw = 900 := by simpa [prior, claimedOut] using hraw.symm
  have e : ((reader.decodeRecorded 900).map Prod.fst) = some 11 := rfl
  rw [← h900, hdec] at e
  have haid : s.aid = 11 := by simpa using e
  refine Custody.RotationRefusals.earlier_refutation_value_refused s adv fun x hx => ?_
  rw [hafter, ← hrp, ← hp, htok, ← hreg, haid]
  rw [hout] at hx
  revert x
  decide

/-! ### An unrelated token

The successor holds an unrelated funding token and the checkpoint's own token goes to change at another
address, the transaction paying the refuter and the treasury as before. The spent checkpoint holds the
identifier's token and not the unrelated one, so no carried step names the unrelated token. -/

private def other : Singular.TokenId := ⟨37, 12⟩
private def fundsWithOther : ObservedOutput := { cash 96 0 6 10 with assets := [(other, 1)] }
private def tokenStart : CandidateWorld := ⟨[], [prior, fundsWithOther], [], [], []⟩
private def wrongToken : ObservedOutput := { nextOut 111 109 with assets := [(other, 1)] }
private def changeWithActive : ObservedOutput := { cash 107 2 6 10 with assets := [(active, 1)] }
private def swapped := observation (redeemers := 3) [prior, fundsWithOther]
  [wrongToken, {cash 107 1 42 6 with datum := .application 803, assets := [(attestationAsset, 1)]},
    changeWithActive]
  [(attestationAsset, 1)] (invoked := [attestationAsset.policy]) (interval := ⟨6, 7⟩) (donation := 7)
private def tokenFinish := advanceWorld tokenStart swapped
private def observed : Transaction tokenStart tokenFinish :=
  ⟨107, swapped, 0, by constructor <;> first | rfl | decide⟩

/-- Given the earlier refutation whose successor holds an unrelated token and whose change carries the
identifier's token, when its transaction is carried with that unrelated token, then there is none: the
token of a carried advance is the identifier's, and the spent checkpoint holds one of it. -/
theorem earlier_refutation_with_an_unrelated_token_is_not_carried :
    ¬ ∃ s : CarriedSuspension reader observed,
      s.action = .refuteEarlier Suspension.Scenarios.first 42 ∧ s.old = prior ∧ s.token = other := by
  rintro ⟨s, hact, hold, htok⟩
  have adv : s.action.advances = true := by rw [hact]; rfl
  have held := (Custody.RotationRefusals.advance_token_is_the_identifiers s adv).2
  rw [hold, htok] at held
  revert held
  decide

/-! ### Another registry's token in the spent output

The spent checkpoint holds the identifier's token of two registries, the deployment's (policy 8) and another
(policy 37), and a funding input adds ten lovelace. The transaction keeps one of the two in the successor
and sends the other to change at another address, paying the refuter and the treasury as before. With the
deployment's token kept the step is carried. With the other registry's token kept there is none: the
registry is the deployment's, so the deployment's token must stay at the script. -/

private def altRegistry : Singular.TokenId := ⟨37, 9⟩
private def tokenFor (r : Singular.TokenId) := activeAsset reader.hash reader.code r 11
private def both : ObservedOutput := { prior with assets := [(active, 1), (tokenFor altRegistry, 1)] }
private def funding : ObservedOutput := cash 96 0 6 10
private def sharedStart : CandidateWorld := ⟨[], [both, funding], [], [], []⟩
private def resultOut (r : Singular.TokenId) : ObservedOutput :=
  { nextOut 111 109 with assets := [(tokenFor r, 1)] }
private def exchange (r t : Singular.TokenId) := observation (redeemers := 3) [both, funding]
  [resultOut r, {cash 107 1 42 6 with datum := .application 803, assets := [(attestationAsset, 1)]},
    { cash 107 2 6 10 with assets := [(tokenFor t, 1)] }]
  [(attestationAsset, 1)] (invoked := [attestationAsset.policy]) (interval := ⟨6, 7⟩) (donation := 7)
private def finish (r t : Singular.TokenId) := advanceWorld sharedStart (exchange r t)

/-- The step of the earlier refutation on the spent output holding both tokens, run under the registry
`r` and keeping its token in the successor, when the deployment of the spent script is `r`. -/
private def carry (r t : Singular.TokenId)
    (ledger : ValidLedger sharedStart (finish r t) (exchange r t))
    (deployed : reader.deployedAt both.credential = some ⟨r, rp, Suspension.Scenarios.p⟩)
    (held : quantity both (tokenFor r) = 1)
    (enough : 6 ≤ paidToAddressNaming reader (exchange r t).outputs 42 both.reference)
    (datum : Carries reader (tokenFor r) 11 (resultOut r) movedState)
    (value : SuccessorHoldsItsState terms rp (tokenFor r) movedState (resultOut r))
    (unminted : Assets.mintQty (exchange r t).assets (tokenFor r) = 0) :
    CarriedSuspension reader
      (show Transaction sharedStart (finish r t) from ⟨107, exchange r t, 0, ledger⟩) where
  p := Suspension.Scenarios.p
  e := attesting
  aid := 11
  before := .checkpointClaimed Suspension.Scenarios.tip claim
  old := both
  action := .refuteEarlier Suspension.Scenarios.first 42
  now := 6
  flow := Suspension.Witnesses.refutedFlow 42
  after := .base movedState
  past := attesting_claimed
  input := rfl
  datum := ⟨900, rfl, rfl⟩
  executed := by decide
  successorIndex := 0
  attested := fun _ _ h => by cases h; exact ⟨rfl, _, rfl, rfl, rfl, rfl⟩
  redeemers := fun _ h => by cases h; rfl
  token := tokenFor r
  rp := rp
  registry := r
  paid := by
    intro a
    by_cases h : a = 42
    · subst a
      exact enough
    · have h' : ¬ (42 = a) := fun e => h e.symm
      simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo,
            Suspension.Witnesses.refutedFlow, h']
  spentDeployed := fun _ => deployed
  spentUnstaked := fun _ => rfl
  tokenNamed := fun _ => ⟨rfl, fun _ => held⟩
  spentHolds := fun _ => by decide
  noMint := fun _ => unminted
  successor := fun _ => ⟨resultOut r, ⟨rfl, rfl⟩, datum, fun _ => rfl, fun _ => ⟨rfl, rfl⟩, value,
    (fun _ _ h => by cases h), (fun _ h => by cases h)⟩
  scriptInput := fun _ h => by cases h
  donation := fun _ _ _ _ => rfl

/-- Given the spent checkpoint holding the identifier's token of the deployment's registry and of another,
when the deployment's token stays in the successor, then a transaction carries the step. -/
theorem earlier_refutation_keeping_the_deployments_token_is_carried :
    ∃ (tx : Transaction sharedStart (finish rid altRegistry)) (s : CarriedSuspension reader tx),
      s.action = .refuteEarlier Suspension.Scenarios.first 42 ∧ s.old = both ∧ s.registry = rid ∧
      tx.creates (resultOut rid) ∧ tx.observation = exchange rid altRegistry := by
  have good : ValidLedger sharedStart (finish rid altRegistry) (exchange rid altRegistry) := by
    constructor <;> first | rfl | decide
  exact ⟨_, carry rid altRegistry good rfl (by decide) (by decide) ⟨rfl, rfl⟩ (by decide) (by decide),
    rfl, rfl, rfl, ⟨rfl, rfl⟩, rfl⟩

/-- Given the same spent checkpoint, when the other registry's token stays in the successor and the
deployment's token goes to change, then there is no carried step under that registry: the registry of the
spent script is the deployment's. -/
theorem earlier_refutation_under_another_registry_is_not_carried :
    ¬ ∃ (tx : Transaction sharedStart (finish altRegistry rid)) (s : CarriedSuspension reader tx),
      s.action = .refuteEarlier Suspension.Scenarios.first 42 ∧ s.old = both ∧
      s.registry = altRegistry ∧ tx.observation = exchange altRegistry rid := by
  rintro ⟨tx, s, hact, hold, hreg, hobs⟩
  have adv : s.action.advances = true := by rw [hact]; rfl
  obtain ⟨d, hd, hdr, -, -⟩ := Custody.RotationRefusals.advance_runs_under_its_deployment s adv
  have hc : reader.deployedAt s.old.credential =
      some ⟨rid, Registry.Examples.p, Suspension.Scenarios.p⟩ := by rw [hold]; rfl
  rw [hc] at hd
  cases hd
  rw [hreg] at hdr
  revert hdr
  decide

end EarlierRefutation

/-- Given the funded initial world, when genesis, the two bookings, the fold, the advance, the
pledge and the ledger step to the suspended checkpoint run, then the world the conviction runs in is
reachable under the public registry model. That last step is a ledger step only. -/
private theorem suspended_world_reachable : Reach suspendedWorld :=
  neutral world_reachable suspendedTx (by decide) (by decide) (by decide) rfl rfl rfl

/-- **A conviction of a suspended checkpoint and a return, each paid exactly what it is owed.** One
transaction, in a world the public registry model reaches, convicts a suspended checkpoint and returns
an expired request, the two sharing the address `A`. The conviction owes `A` the checkpoint's pool (2):
a suspended checkpoint holds no freeze bond. The return owes `A` the request's lovelace less the tip
(16). The transaction pays `A` exactly their sum (18), the conviction's in an output naming the
checkpoint and the return's in an output naming the request; the convictor's deposit share goes to
another address. The application accepts the transaction and the composed refund holds. A settlement
is not composed this way: it shares no transaction. -/
theorem suspended_conviction_and_return_paid_exactly_is_accepted :
    ∃ (i : Interpretation) (aenv : Application.Env) (rp : Registry.Params)
      (cp : Checkpoint.Params) (release : PublishedRelease) (w w' : CandidateWorld)
      (tx : Transaction w w') (conviction : CarriedSuspension i tx) (commit : TrieCommit)
      (A : Checkpoint.Addr) (request : Singular.OutRef) (convictionRefund returnRefund : Nat),
      CandidateReachable i.hash i.code commit release w ∧
      accepted i aenv rp cp release tx.observation = true ∧
      (∃ payee commitment, conviction.action = .base (.convict payee commitment)) ∧
      (∃ live rotation, conviction.before = .checkpointSuspended live rotation ∧ convictionRefund = live.pool) ∧
      tx.observation.actions = [.returnRegistration request] ∧
      0 < convictionRefund ∧ 0 < returnRefund ∧
      sflowOwed conviction.flow A = convictionRefund ∧
      returnsOwed i release tx.observation A = returnRefund ∧
      paidToAddressNaming i tx.observation.outputs A conviction.old.reference = convictionRefund ∧
      paidToAddressNaming i tx.observation.outputs A request = returnRefund ∧
      paidToAddress i tx.observation.outputs A = convictionRefund + returnRefund ∧
      ComposedRefundsPaid i release tx.observation [conviction.flow] := by
  refine ⟨RefundExample.i, RefundExample.aenv, RefundExample.rp, Checkpoint.Examples.p,
    RefundExample.release, _, _, suspendedConvictionTx, suspendedConviction, RefundExample.commit, 42,
    request2.reference, 2, 16, suspended_world_reachable, by decide, ⟨_, _, rfl⟩, ⟨_, _, rfl, rfl⟩, rfl,
    by decide, by decide, by decide, by decide, by decide, by decide, by decide, ?_⟩
  simpa using composed_refunds_paid (aenv := aenv) (rp := rp) (cp := Checkpoint.Examples.p)
    (release := release) suspendedConvictionTx [] [suspendedConviction]
    (by simp [CarriedSuspension.spent, suspendedConviction]) (by decide)

end CardanoKeri.Application.Custody.RefundExample
