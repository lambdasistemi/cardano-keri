import CardanoKeri.RefundComposition
import CardanoKeri.Signer.CheckpointRefusals
import CardanoKeri.CheckpointSuspensionWitnesses

/-! **The honest checkpoint spends are still spends of the model.**

One concrete transaction for each: the rotation, the freeze, the top-up and the conviction of an
base checkpoint, carried as a `CarriedSpend` over the witnesses' own histories
(`Signer/CheckpointRefusals.lean`); and the suspension, the settlement, the top-up and the
conviction of the suspended machine, carried as a `CarriedSuspension`. The refutation is
`RefundExample.RefutationByAnotherRotation.honest_refutation_is_carried`. -/
namespace CardanoKeri.Application.Custody.SpendAcceptance

open SingularApplicationHeld
open Checkpoint

/-! ## The base machine -/

section Ordinary
open CardanoKeri.Signer CardanoKeri.Signer.Run CardanoKeri.Checkpoint.Examples

/-- The premises the signer's example accepts are those of a spend edge. -/
private theorem edge_of {i : Interpretation} {rp : CardanoKeri.Registry.Params}
    {p : Checkpoint.Params} {env : SystemEnv} {token : Singular.TokenId} {aid : AID}
    {w w' : CandidateWorld} {tx : Transaction w w'} {s : Sys} {old out : ObservedOutput}
    {action : Checkpoint.Action} {now : Slot} {flow : Checkpoint.Flow} {state : Checkpoint.State}
    (accepted : SpendAccepted i rp p env token aid tx s old out action now flow state) :
    ∃ s', SpendEdge p env (releaseTerms i rp p) token aid tx s s' old out action now flow state := by
  obtain ⟨input, created, datum, ordinary, executed, opened, writer, paid, atScript, holdsState,
    deployed, unstaked, noMint, holder, scriptInput, scriptOutput⟩ := accepted
  exact ⟨_, ⟨input, created, datum, ordinary, executed, opened, writer, rfl, paid, deployed,
    unstaked, atScript, holdsState, noMint, holder, scriptInput, scriptOutput⟩⟩

/-- Given the registered checkpoint of the signer's example, when it is rotated keeping the bond,
then a transaction carries the spend. -/
theorem honest_rotation_is_accepted :
    ∃ (w' : CandidateWorld) (tx : Transaction foldWorld w')
      (s : CarriedSpend (releaseTerms i rp Checkpoint.Examples.p) tx),
      s.action = .rotate 1 .keep 6 ∧ s.old = carrier ∧ s.out = advanced := by
  obtain ⟨_, edge⟩ := edge_of (keepSpend Examples.env (identity := 103) (obs := advanceObs)
    advanceLedger rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
    (by signer_decide) (flowPaid_of_payments (by signer_decide)))
  exact ⟨_, _, ⟨_, _, _, _, _, _, _, _, _, _, _, _, _,
    keepPath Examples.env (by signer_decide), edge⟩, rfl, rfl, rfl⟩

/-- Given the drained checkpoint, when it is frozen, then a transaction carries the spend. -/
theorem honest_freeze_is_accepted :
    ∃ (w' : CandidateWorld) (tx : Transaction (after foldWorld drainObs) w')
      (s : CarriedSpend (releaseTerms i rp p5) tx),
      s.action = .freeze 2 6 ∧ s.old = drained ∧ s.out = frozen := by
  obtain ⟨_, edge⟩ := edge_of (freezeSpend Examples.env (identity := 106) (obs := freezeObs)
    freezeLedger rfl rfl rfl ⟨rfl, _, rfl, rfl, rfl, rfl⟩ (by signer_decide) (by signer_decide)
    (by signer_decide) (flowPaid_of_payments (by signer_decide)))
  exact ⟨_, _, ⟨_, _, _, _, _, _, _, _, _, _, _, _, _,
    drainedPath Examples.env (by signer_decide) (by signer_decide) ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl,
    edge⟩, rfl, rfl, rfl⟩

/-- Given the registered checkpoint, when its pool is topped up, then a transaction carries the
spend. -/
theorem honest_topUp_is_accepted :
    ∃ (w' : CandidateWorld) (tx : Transaction foldWorld w')
      (s : CarriedSpend (releaseTerms i rp Checkpoint.Examples.p) tx),
      s.action = .topUp 2 ∧ s.old = carrier ∧ s.out = toppedUp := by
  obtain ⟨_, edge⟩ := edge_of (topUpSpend Examples.env (identity := 103) (obs := topUpObs)
    topUpLedger rfl rfl rfl (by signer_decide) (by signer_decide) (by signer_decide)
    (flowPaid_of_payments (by signer_decide)))
  exact ⟨_, _, ⟨_, _, _, _, _, _, _, _, _, _, _, _, _,
    keepPath Examples.env (by signer_decide), edge⟩, rfl, rfl, rfl⟩

/-- Given the rotated checkpoint with an open commitment, when it is convicted, then a transaction
carries the spend. -/
theorem honest_conviction_is_accepted :
    ∃ (w' : CandidateWorld) (tx : Transaction pledgeWorld w')
      (s : CarriedSpend (releaseTerms i rp Checkpoint.Examples.p) tx),
      s.action = .convict 7 commitment ∧ s.old = advanced ∧ s.out = convicted := by
  obtain ⟨_, edge⟩ := edge_of (convictSpend Examples.env (identity := 105) (obs := convictionObs)
    convictionLedger rfl rfl rfl (by signer_decide) ⟨rfl, _, rfl, rfl, rfl⟩ (by signer_decide)
    (by signer_decide) (by signer_decide) (by signer_decide) (by signer_decide)
    (flowPaid_of_payments (by signer_decide)))
  exact ⟨_, _, ⟨_, _, _, _, _, _, _, _, _, _, _, _, _,
    openedPath Examples.env (rotatedPath Examples.env (by signer_decide) (by signer_decide)
      ⟨rfl, _, rfl, rfl, rfl, rfl⟩ rfl), edge⟩, rfl, rfl, rfl⟩

/-- The signer's environment, its attestations naming the successor output `successor`. -/
def naming (successor : Nat) (env : SystemEnv) : SystemEnv := fun aid =>
  { env aid with advanceReads := { (env aid).advanceReads with
      spend := fun kind epoch sn next =>
        ((env aid).advanceReads.spend kind epoch sn next).map fun read =>
          { read with
            successor := successor
            transaction := { read.transaction with mint :=
              [((env aid).advanceReads.policy.asset (.spend (kind.naming successor) 111 read.input), 1)] } } } }

/-- The advance attestation that names the second output. -/
private def secondOutputAsset :=
  Attestation.Fixtures.advancePolicy.asset (.spend (.advance 1) 111 ⟨102, 1⟩)

/-- The successor of the signer's rotation as the second output of its transaction. -/
def secondSuccessor : ObservedOutput := { advanced with reference := ⟨103, 1⟩ }

/-- The signer's rotation with the payment of the premium first and the successor second. -/
private def secondObs := observation (redeemers := 3) [carrier, relayerFunds]
  [{cash 103 0 6 1 with datum := .application 800}, secondSuccessor,
    {cash 103 2 6 10 with assets := [(secondOutputAsset, 1)]}]
  [(secondOutputAsset, 1)] (invoked := [54])

private theorem secondLedger : LedgerObservationCorrespondence foldWorld (after foldWorld secondObs)
    secondObs.assets secondObs.inputs secondObs.outputs 0 secondObs.donation := by
  constructor <;> first | rfl | decide

/-- Given the registered checkpoint of the signer's example, when it is rotated, the successor being
the second output and its attestation naming the second output, then a transaction carries the
spend. -/
theorem honest_rotation_with_the_successor_second_is_accepted :
    ∃ (w' : CandidateWorld) (tx : Transaction foldWorld w')
      (s : CarriedSpend (releaseTerms i rp Checkpoint.Examples.p) tx),
      s.action = .rotate 1 .keep 6 ∧ s.old = carrier ∧ s.out = secondSuccessor ∧
      tx.observation.outputs[1]? = some secondSuccessor := by
  have accepted : SpendAccepted i rp Checkpoint.Examples.p (naming 1 Examples.env) active 11
      (⟨103, secondObs, 0, secondLedger⟩ : Transaction _ _) registered
      carrier secondSuccessor (.rotate 1 .keep 6) 3 rotatedFlow (.checkpointLive rotatedLive) :=
    ⟨by signer_decide, ⟨⟨rfl, rfl⟩, ⟨rfl, _, rfl, rfl, rfl, rfl⟩, fun _ h => by cases h⟩, ⟨rfl, rfl⟩,
      (by intro _ _ h; cases h),
      Step.rotateKeepPaid 3 1 6 (by signer_decide) (by decide) (by decide), rfl, by signer_decide,
      flowPaid_of_payments (by signer_decide), (fun _ _ => by decide),
      (fun _ => ⟨origin, rfl, by decide⟩), (fun _ => ⟨_, rfl⟩), (fun _ => rfl),
      (fun _ => by signer_decide), (fun _ _ h => by cases h), (fun _ h => by cases h),
      (fun _ h => by cases h)⟩
  obtain ⟨_, edge⟩ := edge_of accepted
  exact ⟨_, _, ⟨_, _, _, _, _, _, _, _, _, _, _, _, _,
    keepPath (naming 1 Examples.env) (by signer_decide), edge⟩, rfl, rfl, rfl, rfl⟩

/-- Given the signer's rotation whose successor is the first output, when its attestation names the
second, then there are no premises: the attestation is minted and the rotation would otherwise run. -/
theorem rotation_attesting_the_second_output_for_the_first_is_refused :
    (naming 1 Examples.env 11).rotationTo 0 0 1 = true ∧
    ∀ (w w' : CandidateWorld) (tx : Transaction w w') (s s' : Sys) (now : Slot)
      (flow : Checkpoint.Flow) (state : Checkpoint.State),
      ¬ SpendEdge Checkpoint.Examples.p (naming 1 Examples.env) (releaseTerms i rp Checkpoint.Examples.p)
        active 11 tx s s' carrier advanced (.rotate 1 .keep 6) now flow state := by
  refine ⟨by signer_decide, fun w w' tx s s' now flow state edge => ?_⟩
  have correspondence := edge.created.2.1
  have executed := edge.executed
  generalize s.states 11 = source at correspondence executed
  cases executed <;>
    (obtain ⟨_, read, selected, _, _, same⟩ := correspondence
     simp only [naming, Option.map_eq_some_iff] at selected
     obtain ⟨_, _, rfl⟩ := selected
     cases same)

end Ordinary

/-! ## The suspended machine -/

open Checkpoint.Suspension.Scenarios (tip moved first second conviction)

private def rid : Singular.TokenId := ⟨8, 9⟩

/-- The claim on the registered checkpoint: the claimant at address 42 claims the second rotation
at slot 2 with the stake of 11. -/
def claim : Suspension.Claim := ⟨42, second, 2, 11⟩

/-- The claim on the rotated checkpoint, by the claimant at address 4. -/
def movedClaim : Suspension.Claim := ⟨4, second, 2, 11⟩

/-- The interpretation of the examples: the checkpoint script 111 is deployed with the parameters
of the suspension scenarios; datums 910 to 917 record the checkpoint states; datum 920 names the
output 201, datum 921 the output 205 and datum 922 the output 1 of transaction 102 as the input a
payment repays. -/
def reader : Interpretation where
  economicsOf := fun _ => ⟨Registry.Examples.p, Suspension.Scenarios.p.base⟩
  hash := fun bytes => bytes.headD 0
  code := fun _ => [11]
  keyOf := id
  decode := fun _ => none
  decodeConfiguration := fun _ => none
  decodeCheckpoint := fun raw =>
    if raw = 915 then some ⟨11, .checkpointConvicted moved.hash⟩
    else if raw = 916 then some ⟨11, (Checkpoint.State.checkpointLive moved).datumFacts⟩ else none
  decodeRecorded := fun raw => match raw with
    | 910 => some (11, CheckpointSuspensionDatum.datumFacts (.base (.checkpointLive tip)))
    | 911 => some (11, CheckpointSuspensionDatum.datumFacts (.checkpointClaimed tip claim))
    | 912 => some (11, CheckpointSuspensionDatum.datumFacts (.checkpointSuspended tip second))
    | 913 => some (11, CheckpointSuspensionDatum.datumFacts
        (.checkpointClaimed { tip with toppedUp := true } claim))
    | 914 => some (11, CheckpointSuspensionDatum.datumFacts (.checkpointClaimed moved movedClaim))
    | 917 => some (11, CheckpointSuspensionDatum.datumFacts
        (.checkpointSuspended tip Checkpoint.Suspension.Scenarios.first))
    | _ => none
  addressOf := fun raw => ⟨raw, none⟩
  addressOf_plain := fun _ _ => rfl
  addressOf_credential := fun _ => rfl
  ledgerBytes := fun a => match a with | ⟨c, none⟩ => some c | ⟨_, some _⟩ => none
  ledgerBytes_injective := by
    rintro ⟨c, _ | s⟩ ⟨c', _ | s'⟩ bytes h h' <;> grind
  deployedAt := fun c =>
    if c = 111 then some ⟨rid, Registry.Examples.p, Suspension.Scenarios.p⟩ else none
  decodeRepayment := fun raw =>
    if raw = 920 then some ⟨201, 0⟩ else if raw = 921 then some ⟨205, 0⟩
    else if raw = 922 then some ⟨102, 1⟩ else none
  decodersDisjoint := by
    intro raw h
    exact absurd rfl h
  repaymentDisjoint := by
    intro raw h
    by_cases h920 : raw = 920
    · subst h920; exact ⟨rfl, rfl, rfl, rfl⟩
    · by_cases h921 : raw = 921
      · subst h921; exact ⟨rfl, rfl, rfl, rfl⟩
      · by_cases h922 : raw = 922
        · subst h922; exact ⟨rfl, rfl, rfl, rfl⟩
        · simp [h920, h921, h922] at h
  requestNotCheckpoint := by
    intro raw h
    exact absurd rfl h
  requestNotRecorded := by
    intro raw h
    exact absurd rfl h

def active : Singular.TokenId := activeAsset reader.hash reader.code rid 11

private def cash (tx index owner amount : Nat) : ObservedOutput :=
  ⟨⟨tx, index⟩, owner, amount, .empty, [], none⟩

/-- A checkpoint output at the script 111, with no stake credential, holding the token. -/
def checkpointAt (tx lovelace datum : Nat) : ObservedOutput :=
  ⟨⟨tx, 0⟩, 111, lovelace, .application datum, [(active, 1)], none⟩

/-- The base checkpoint: minimum ADA 4, deposit 100, freeze bond 5, pool 2. -/
def ordinaryOut : ObservedOutput := checkpointAt 200 111 910
/-- The claimed checkpoint: the ordinary one and the stake 11. -/
def claimedOut : ObservedOutput := checkpointAt 201 122 911
/-- The claimed rotated checkpoint: minimum ADA 4, deposit 100, freeze bond 5, stake 11. -/
def movedClaimedOut : ObservedOutput := checkpointAt 205 120 914

private def observation (inputs outputs : List ObservedOutput) (redeemers : Nat) : Observation :=
  { assets := ⟨inputs.map (·.reference), outputs.map (fun o => ⟨o.assets⟩), [], []⟩,
    inputs := inputs, outputs := outputs, referenceInputs := [], referenceOutputs := [],
    interval := ⟨2, 3⟩, donation := 0, redeemers, actions := [] }

private def payment (tx index to amount datum : Nat) : ObservedOutput :=
  { cash tx index to amount with datum := .application datum }

private def suspensionWorld : CandidateWorld := ⟨[], [ordinaryOut, cash 90 0 42 11], [], [], []⟩
private def suspensionObserved : Observation := observation (redeemers := 3) [ordinaryOut, cash 90 0 42 11] [checkpointAt 202 122 911]
private theorem suspensionLedger : LedgerObservationCorrespondence suspensionWorld
    (Signer.Run.after suspensionWorld suspensionObserved) suspensionObserved.assets suspensionObserved.inputs
    suspensionObserved.outputs 0 suspensionObserved.donation := by
  constructor <;> first | rfl | decide

/-- Given the registered checkpoint, when the claimant opens a claim on its second rotation, then a
transaction carries the suspension: the successor holds the spent lovelace and the stake. Its three
redeemers are the spend, the claim's mint and the event attestation the claim asks for; neither mint is
in the observation yet (issue 777). -/
theorem honest_suspension_is_carried :
    ∃ (w w' : CandidateWorld) (tx : Transaction w w') (s : CarriedSuspension reader tx),
      s.action = .suspend second 42 ∧ s.before = .base (.checkpointLive tip) ∧
      s.old = ordinaryOut ∧ tx.observation =
        observation (redeemers := 3) [ordinaryOut, cash 90 0 42 11] [checkpointAt 202 122 911] := by
  refine ⟨_, _, ⟨202, suspensionObserved, 0, suspensionLedger⟩,
    { p := Suspension.Scenarios.p, e := Suspension.Witnesses.reuse, aid := 11,
      before := .base (.checkpointLive tip), old := ordinaryOut, action := .suspend second 42, now := 2,
      flow := { stakeIn := 11 }, after := .checkpointClaimed tip claim,
      past := ⟨Suspension.Scenarios.booked, by decide⟩, input := rfl, datum := ⟨910, rfl, rfl⟩,
      executed := by decide, successorIndex := 0, attested := (fun _ _ h => by cases h), redeemers := (fun _ h => by cases h),
      token := active, rp := Registry.Examples.p, registry := rid,
      paid := fun a => by
        simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo],
      spentDeployed := fun _ => rfl, spentUnstaked := fun _ => rfl,
      tokenNamed := fun _ => ⟨rfl, fun h => by simp [Suspension.SAction.advances] at h⟩,
      spentHolds := (fun h => by simp [Suspension.SAction.advances] at h),
      noMint := fun _ => by decide,
      successor := fun _ => ⟨checkpointAt 202 122 911, ⟨rfl, rfl⟩, ⟨by decide, 911, rfl, rfl⟩, fun _ => rfl,
        fun _ => ⟨rfl, rfl⟩, ⟨rfl, by decide⟩, (fun _ _ h => by cases h), (fun _ h => by cases h)⟩,
      scriptInput := (fun _ h => by cases h),
      donation := fun _ _ h => by cases h }, rfl, rfl, rfl, rfl⟩

private def settlementWorld : CandidateWorld := ⟨[], [claimedOut], [], [], []⟩
private def settlementObserved : Observation := observation (redeemers := 1) [claimedOut] [checkpointAt 203 106 912, payment 203 1 42 16 920]
private theorem settlementLedger : LedgerObservationCorrespondence settlementWorld
    (Signer.Run.after settlementWorld settlementObserved) settlementObserved.assets settlementObserved.inputs
    settlementObserved.outputs 0 settlementObserved.donation := by
  constructor <;> first | rfl | decide

/-- Given the claimed checkpoint, when its claim is settled, then a transaction carries the
settlement, on its own and with the token: the successor holds the spent lovelace less the freeze
bond and the stake, and both are paid to the claimant. -/
theorem honest_settlement_is_carried :
    ∃ (w w' : CandidateWorld) (tx : Transaction w w') (s : CarriedSuspension reader tx),
      s.action = .settle ∧ s.before = .checkpointClaimed tip claim ∧ s.old = claimedOut ∧
      tx.observation =
        observation (redeemers := 1) [claimedOut] [checkpointAt 203 106 912, payment 203 1 42 16 920] := by
  refine ⟨_, _, ⟨203, settlementObserved, 0, settlementLedger⟩,
    { p := Suspension.Scenarios.p, e := Suspension.Witnesses.reuse, aid := 11,
      before := .checkpointClaimed tip claim, old := claimedOut, action := .settle, now := 6,
      flow := { base := { hunter := some { addr := 42, b := 5 } }, stakeOut := some (42, 11) },
      after := .checkpointSuspended tip second,
      past := ⟨Suspension.Scenarios.booked ++ [(2, .suspend second 42)], by decide⟩, input := rfl,
      datum := ⟨911, rfl, rfl⟩, executed := by decide, successorIndex := 0, attested := (fun _ _ h => by cases h), redeemers := (fun _ h => by cases h; rfl),
      token := active, rp := Registry.Examples.p,
      registry := rid,
      paid := fun a => by
        by_cases claimant : a = 42
        · subst claimant; decide
        · have other : ¬ (42 = a) := fun same => claimant same.symm
          simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo, other],
      spentDeployed := fun _ => rfl, spentUnstaked := fun _ => rfl,
      tokenNamed := fun _ => ⟨rfl, fun h => by simp [Suspension.SAction.advances] at h⟩,
      spentHolds := (fun h => by simp [Suspension.SAction.advances] at h),
      noMint := fun _ => by decide,
      successor := fun _ => ⟨checkpointAt 203 106 912, ⟨rfl, rfl⟩, ⟨by decide, 912, rfl, rfl⟩, fun _ => rfl,
        fun _ => ⟨rfl, rfl⟩, ⟨by decide, by decide⟩, (fun _ _ h => by cases h),
        (fun _ h => by cases h)⟩,
      scriptInput := (fun _ h => by cases h),
      donation := fun _ _ _ h => by simp [Suspension.SAction.advances] at h }, rfl, rfl, rfl, rfl⟩

private def topUpWorld : CandidateWorld := ⟨[], [claimedOut, cash 90 0 42 2], [], [], []⟩
private def topUpObserved : Observation := observation (redeemers := 1) [claimedOut, cash 90 0 42 2] [checkpointAt 204 124 913]
private theorem topUpLedger : LedgerObservationCorrespondence topUpWorld
    (Signer.Run.after topUpWorld topUpObserved) topUpObserved.assets topUpObserved.inputs
    topUpObserved.outputs 0 topUpObserved.donation := by
  constructor <;> first | rfl | decide

/-- Given the claimed checkpoint, when its pool is topped up, then a transaction carries the
spend: it donates nothing. -/
theorem honest_topUp_of_a_claimed_checkpoint_is_carried :
    ∃ (w w' : CandidateWorld) (tx : Transaction w w') (s : CarriedSuspension reader tx),
      s.action = .base (.topUp 2) ∧ s.before = .checkpointClaimed tip claim ∧ s.old = claimedOut ∧
      tx.observation = observation (redeemers := 1) [claimedOut, cash 90 0 42 2] [checkpointAt 204 124 913] := by
  refine ⟨_, _, ⟨204, topUpObserved, 0, topUpLedger⟩,
    { p := Suspension.Scenarios.p, e := Suspension.Witnesses.reuse, aid := 11,
      before := .checkpointClaimed tip claim, old := claimedOut, action := .base (.topUp 2), now := 3,
      flow := { base := { poolIn := 2 } },
      after := .checkpointClaimed { tip with pool := 4, toppedUp := true } claim,
      past := ⟨Suspension.Scenarios.booked ++ [(2, .suspend second 42)], by decide⟩, input := rfl,
      datum := ⟨911, rfl, rfl⟩, executed := by decide, successorIndex := 0, attested := (fun _ _ h => by cases h), redeemers := (fun _ h => by cases h),
      token := active, rp := Registry.Examples.p,
      registry := rid,
      paid := fun a => by
        simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo],
      spentDeployed := fun _ => rfl, spentUnstaked := fun _ => rfl,
      tokenNamed := fun _ => ⟨rfl, fun h => by simp [Suspension.SAction.advances] at h⟩,
      spentHolds := (fun h => by simp [Suspension.SAction.advances] at h),
      noMint := fun _ => by decide,
      successor := fun _ => ⟨checkpointAt 204 124 913, ⟨rfl, rfl⟩, ⟨by decide, 913, rfl, rfl⟩, fun _ => rfl,
        fun h => absurd rfl (h 2), ⟨by decide, by decide⟩, (fun _ _ h => by cases h),
        (fun _ _ => by decide)⟩,
      scriptInput := (fun _ _ => by decide),
      donation := fun _ _ _ h => by simp [Suspension.SAction.advances] at h }, rfl, rfl, rfl, rfl⟩

private def convictionWorld : CandidateWorld := ⟨[], [movedClaimedOut], [], [], []⟩
private def convictionObserved : Observation := observation (redeemers := 5) [movedClaimedOut]
    [checkpointAt 206 4 915, payment 206 1 6 5 921, payment 206 2 7 100 921,
      payment 206 3 4 11 921]
private theorem convictionLedger : LedgerObservationCorrespondence convictionWorld
    (Signer.Run.after convictionWorld convictionObserved) convictionObserved.assets convictionObserved.inputs
    convictionObserved.outputs 0 convictionObserved.donation := by
  constructor <;> first | rfl | decide

/-- Given a claimed checkpoint and the scenario's conviction evidence, which the machine accepts at the
key state after the move, when it is convicted, then a transaction carries the spend: the convicted
output holds the minimum ADA, the conviction pays its refund and its convictor, and the claimant has
the stake back. -/
theorem honest_conviction_of_a_claimed_checkpoint_is_carried :
    ∃ (w w' : CandidateWorld) (tx : Transaction w w') (s : CarriedSuspension reader tx),
      s.action = .base (.convict 7 conviction) ∧ s.before = .checkpointClaimed moved movedClaim ∧
      s.old = movedClaimedOut ∧ tx.observation =
        observation (redeemers := 5) [movedClaimedOut]
          [checkpointAt 206 4 915, payment 206 1 6 5 921, payment 206 2 7 100 921,
            payment 206 3 4 11 921] := by
  refine ⟨_, _, ⟨206, convictionObserved, 0, convictionLedger⟩,
    { p := Suspension.Scenarios.p, e := Suspension.Scenarios.healthy.read, aid := 11,
      before := .checkpointClaimed moved movedClaim, old := movedClaimedOut,
      action := .base (.convict 7 conviction), now := 5,
      flow := ⟨Suspension.Scenarios.convictionPays, 0, some (4, 11), 0⟩,
      after := .base (.checkpointConvicted ⟨1, 2⟩),
      past := ⟨Suspension.Scenarios.emptyClaim, by decide⟩, input := rfl,
      datum := ⟨914, rfl, rfl⟩, executed := by decide, successorIndex := 0, attested := (fun _ _ h => by cases h), redeemers := (fun _ h => by cases h; rfl),
      token := active, rp := Registry.Examples.p,
      registry := rid,
      paid := fun a => by
        by_cases refunded : a = 6
        · subst refunded; decide
        by_cases convictor : a = 7
        · subst convictor; decide
        by_cases claimant : a = 4
        · subst claimant; decide
        have h6 : ¬ (6 = a) := fun same => refunded same.symm
        have h7 : ¬ (7 = a) := fun same => convictor same.symm
        have h4 : ¬ (4 = a) := fun same => claimant same.symm
        simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo,
          Suspension.Scenarios.convictionPays, h6, h7, h4],
      spentDeployed := fun _ => rfl, spentUnstaked := fun _ => rfl,
      tokenNamed := fun _ => ⟨rfl, fun h => by simp [Suspension.SAction.advances] at h⟩,
      spentHolds := (fun h => by simp [Suspension.SAction.advances] at h),
      noMint := fun _ => by decide,
      successor := fun _ => ⟨checkpointAt 206 4 915, ⟨rfl, rfl⟩, ⟨by decide, by decide⟩, fun _ => rfl,
        fun _ => ⟨rfl, rfl⟩, ⟨by decide, by decide⟩, (fun _ _ _ => by decide),
        (fun _ h => by cases h)⟩,
      scriptInput := (fun _ h => by cases h),
      donation := fun _ _ _ h => by simp [Suspension.SAction.advances] at h }, rfl, rfl, rfl, rfl⟩

/-- A token of a script that has nothing to do with the checkpoint. -/
def unrelatedAsset : Singular.TokenId := ⟨99, 1⟩

/-- The attestation the rotation of the output `⟨102, 1⟩` mints, naming the output 0. -/
private def advanceToken :=
  Attestation.Fixtures.advancePolicy.asset (.spend (.advance 0) 111 ⟨102, 1⟩)

/-- The attestation reads of `e` in a transaction that also mints the unrelated token. -/
private def beside (e : Checkpoint.Suspension.SEnv) : Checkpoint.Suspension.SEnv :=
  { e with env := { e.env with advanceReads := { e.env.advanceReads with
      spend := fun kind epoch sn next =>
        (e.env.advanceReads.spend kind epoch sn next).map fun read =>
          { read with transaction := { read.transaction with
              mint := read.transaction.mint ++ [(unrelatedAsset, 1)]
              invoked := read.transaction.invoked ++ [unrelatedAsset.policy] } } } } }

/-- The spent checkpoint of the two examples: the output the attestation is minted for. -/
private def spentAt (lovelace datum : Nat) : ObservedOutput :=
  { checkpointAt 102 lovelace datum with reference := ⟨102, 1⟩ }

/-- The rotated checkpoint: minimum ADA 4, deposit 100, freeze bond 5. -/
private def rotatedOut : ObservedOutput := checkpointAt 207 109 916

/-- The spent checkpoint and the money of the sender; the successor, the hunter's payment of the pool
and the change holding the two minted tokens. Four redeemers: the spend, the advance attestation, the
event attestation and the unrelated mint. -/
private def besideObservation (old : ObservedOutput) (funding : Nat) : Observation :=
  let inputs := [old, cash 90 0 3 funding]
  let outputs := [rotatedOut, payment 207 1 3 2 922,
    { cash 207 2 3 1 with assets := [(advanceToken, 1), (unrelatedAsset, 1)] }]
  { assets := ⟨inputs.map (·.reference), outputs.map (fun o => ⟨o.assets⟩),
      [(advanceToken, 1), (unrelatedAsset, 1)], [54, unrelatedAsset.policy]⟩,
    inputs := inputs, outputs := outputs, referenceInputs := [], referenceOutputs := [],
    interval := ⟨9, 10⟩, donation := 0, redeemers := 4, actions := [] }

private def besideWorld (old : ObservedOutput) (funding : Nat) : CandidateWorld :=
  ⟨[], [old, cash 90 0 3 funding], [], [], []⟩

private theorem liftLedger : LedgerObservationCorrespondence (besideWorld (spentAt 106 917) 6)
    (Signer.Run.after (besideWorld (spentAt 106 917) 6) (besideObservation (spentAt 106 917) 6))
    (besideObservation (spentAt 106 917) 6).assets (besideObservation (spentAt 106 917) 6).inputs
    (besideObservation (spentAt 106 917) 6).outputs 0
    (besideObservation (spentAt 106 917) 6).donation := by
  constructor <;> first | rfl | decide

private theorem rotationLedger : LedgerObservationCorrespondence (besideWorld (spentAt 111 910) 1)
    (Signer.Run.after (besideWorld (spentAt 111 910) 1) (besideObservation (spentAt 111 910) 1))
    (besideObservation (spentAt 111 910) 1).assets (besideObservation (spentAt 111 910) 1).inputs
    (besideObservation (spentAt 111 910) 1).outputs 0
    (besideObservation (spentAt 111 910) 1).donation := by
  constructor <;> first | rfl | decide

/-- Given a suspended checkpoint, when the rotation it was settled on lifts it in a transaction that
also runs an unrelated mint, then a transaction of four redeemers carries the lift: the spend, the
advance attestation, the event attestation it asks for and the unrelated mint. A lift asks for no
number. -/
theorem honest_lift_beside_an_unrelated_mint_is_carried :
    ∃ (i : Interpretation) (w w' : CandidateWorld) (tx : Transaction w w')
      (s : CarriedSuspension i tx),
      (∃ r who, s.action = .lift r who) ∧ (∃ l r, s.before = .checkpointSuspended l r) ∧
      tx.observation.redeemers = 4 ∧ (unrelatedAsset, 1) ∈ tx.observation.assets.mint ∧
      unrelatedAsset.policy ∈ tx.observation.assets.invoked := by
  refine ⟨reader, _, _, ⟨207, besideObservation (spentAt 106 917) 6, 0, liftLedger⟩,
    { p := Suspension.Scenarios.p, e := beside Suspension.Scenarios.late.read, aid := 11,
      before := .checkpointSuspended tip Suspension.Scenarios.first, old := (spentAt 106 917), action := .lift Suspension.Scenarios.first 3, now := 9,
      flow := { base := { bIn := 5, hunter := some { addr := 3, pool := 2 } } }, after := .base (.checkpointLive moved),
      past := ⟨Suspension.Scenarios.settled, by decide⟩, input := rfl, datum := ⟨917, rfl, rfl⟩,
      executed := by decide, successorIndex := 0,
      attested := fun a l step => by
        cases step
        exact ⟨rfl, _, rfl, rfl, rfl, rfl⟩,
      redeemers := (fun _ h => by cases h),
      token := active, rp := Registry.Examples.p, registry := rid,
      paid := fun a => by
        by_cases hunter : a = 3
        · subst hunter; decide
        · have other : ¬ (3 = a) := fun same => hunter same.symm
          simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo, other],
      spentDeployed := fun _ => rfl, spentUnstaked := fun _ => rfl,
      tokenNamed := fun _ => ⟨rfl, fun _ => by decide⟩,
      spentHolds := fun _ => by decide,
      noMint := fun _ => by decide,
      successor := fun _ => ⟨rotatedOut, ⟨rfl, rfl⟩, ⟨by decide, rfl⟩, fun _ => rfl,
        fun _ => ⟨rfl, rfl⟩, ⟨by decide, by decide⟩, (fun _ _ h => by cases h),
        (fun _ h => by cases h)⟩,
      scriptInput := (fun _ h => by cases h),
      donation := fun _ _ h => by cases h },
    ⟨_, _, rfl⟩, ⟨_, _, rfl⟩, rfl, by decide, by decide⟩

/-- Given a base checkpoint, when it is rotated in a transaction that also runs an unrelated mint,
then a transaction of four redeemers carries the rotation: the three of a claimed rotation are asked of
a claim only. -/
theorem honest_ordinary_rotation_beside_an_unrelated_mint_is_carried :
    ∃ (i : Interpretation) (w w' : CandidateWorld) (tx : Transaction w w')
      (s : CarriedSuspension i tx),
      (∃ target op who, s.action = .base (.rotate target op who)) ∧
      (∃ l, s.before = .base (.checkpointLive l)) ∧
      tx.observation.redeemers = 4 ∧ (unrelatedAsset, 1) ∈ tx.observation.assets.mint ∧
      unrelatedAsset.policy ∈ tx.observation.assets.invoked := by
  refine ⟨reader, _, _, ⟨207, besideObservation (spentAt 111 910) 1, 0, rotationLedger⟩,
    { p := Suspension.Scenarios.p, e := beside Suspension.Scenarios.healthy.read, aid := 11,
      before := .base (.checkpointLive tip), old := (spentAt 111 910), action := .base (.rotate 2 .keep 3), now := 9,
      flow := { base := { hunter := some { addr := 3, pool := 2 } } }, after := .base (.checkpointLive moved),
      past := ⟨Suspension.Scenarios.booked, by decide⟩, input := rfl, datum := ⟨910, rfl, rfl⟩,
      executed := by decide, successorIndex := 0,
      attested := fun a l step => by
        cases step
        exact ⟨rfl, _, rfl, rfl, rfl, rfl⟩,
      redeemers := (fun _ h => by cases h),
      token := active, rp := Registry.Examples.p, registry := rid,
      paid := fun a => by
        by_cases hunter : a = 3
        · subst hunter; decide
        · have other : ¬ (3 = a) := fun same => hunter same.symm
          simp [sflowOwed, Suspension.SFlow.receivedBy, Suspension.paymentTo, other],
      spentDeployed := fun _ => rfl, spentUnstaked := fun _ => rfl,
      tokenNamed := fun _ => ⟨rfl, fun _ => by decide⟩,
      spentHolds := fun _ => by decide,
      noMint := fun _ => by decide,
      successor := fun _ => ⟨rotatedOut, ⟨rfl, rfl⟩, ⟨by decide, rfl⟩, fun _ => rfl,
        fun _ => ⟨rfl, rfl⟩, ⟨by decide, by decide⟩, (fun _ _ h => by cases h),
        (fun _ h => by cases h)⟩,
      scriptInput := (fun _ h => by cases h),
      donation := fun _ _ h => by cases h },
    ⟨_, _, _, rfl⟩, ⟨_, rfl⟩, rfl, by decide, by decide⟩

end CardanoKeri.Application.Custody.SpendAcceptance
