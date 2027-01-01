import CardanoKeri.CheckpointLifecycleExamples
import CardanoKeri.CheckpointSuspensionScenarios

/-! A conviction in a registry with a fault bound: the rival that cuts every old witness, the
journey that ends with the key terminal, the owner's advance while such a rival is presented, and the
registry without a bound beside it. F is 1 and the roster has four witnesses, so the minimum is 3.
Fixture evidence models verified cryptography only. -/
namespace CardanoKeri.Checkpoint.ConvictionQuorum
open Duplicity JointWitnessRotation CheckpointConviction
open Checkpoint.Examples (p deployment live rotatedLive)

set_option maxRecDepth 10000
set_option maxHeartbeats 2000000

def policy : Policy := ⟨1⟩
def roster : List Nat := [10, 11, 12, 13]

private def event (sn : Nat) (kind : EventKind) (tally : Nat) (digest : String) : Content :=
  ⟨11, sn, kind, 0, [11], .count 1, [11], .count 1, [], [], tally, [], digest⟩

def inception : SignedEvent := signed (event 0 .inception 2 "witnessed/inception") [11] roster
def history0 : EventHistory := .inception inception roster
/-- The writer's rotation: receipts of 10, 11 and 12. -/
def writer : SignedEvent := signed (event 1 .rotation 2 "witnessed/writer") [11] [10, 11, 12]
def history : EventHistory := .rotation history0 writer
/-- The one previous event: the roster, and the key it promised. -/
def prior : Predecessor := history0.predecessor
def context : Context := ⟨1, prior, writer⟩
/-- A second version of the rotation: receipts of 11, 12 and 13. -/
def rival : SignedEvent :=
  signed { writer.event with extension := [99], eventDigest := "witnessed/rival" } [11] [11, 12, 13]
/-- The owner's next rotation. -/
def owners : SignedEvent := signed (event 2 .rotation 2 "witnessed/next") [11] [10, 11, 12]
/-- The attack: signed by the promised key, which is also the writer's signing key, it cuts every old
witness and asks for no receipt. -/
def attack : SignedEvent :=
  signed { writer.event with
    cuts := roster, witnessThreshold := 0, extension := [66], eventDigest := "witness-cutting" } [11] []

/-- The decoded spent checkpoint after the writer's rotation, under a registry's rule. -/
def spent (rule : WitnessProfile) : Tip := history.datum.tip KeyEncoding.symbolic 1 rule

def comparison : Comparison := ⟨spent (.joint policy), rival⟩
def theAttack : Registry.Conviction := ⟨⟨105, 0⟩, ⟨spent (.joint policy), attack⟩⟩

/-! ## The attack -/

/-- Given the previous event with four witnesses and one promised key, when the second version is
signed by that key, which also signed the writer's rotation, cuts all four and asks for no receipt,
then KERI's definition holds, the ordinary rule accepts
it and a registry with a bound refuses it: it fails for the quorum and for nothing else. -/
theorem bounded_registry_refuses_the_witness_cutting_rival :
    rotationValid prior attack = true ∧ duplicityAt 1 1 context attack = true ∧
    accepts (spent .abandoned) attack = true ∧
    accepts (spent (.joint ⟨1⟩)) attack = false ∧
    attack.event.cuts = prior.witnesses ∧ attack.event.adds = [] ∧ attack.receipts = [] ∧
    attack.event.witnessThreshold = 0 ∧ prior.witnesses = roster ∧ roster.length = 4 ∧
    (spent (.joint ⟨1⟩)).previous = some prior ∧ context.prior = prior ∧ context.accepted = writer ∧
    prior.nextKeys = [11] ∧ verifiedSigners writer.event writer.signatures = [11] ∧
    verifiedSigners attack.event attack.signatures = [11] := by
  decide

#guard rotationValid prior writer && rotationValid prior rival && rotationValid prior attack
#guard duplicityAt 1 1 context attack
#guard accepts (spent .abandoned) attack
#guard !accepts (spent (.joint policy)) attack
#guard attack.event.cuts == prior.witnesses && attack.event.adds == [] && attack.receipts == []
#guard (spent (.joint policy)).previous == some prior
#guard policy.required prior.witnesses.length == 3 && (outgoing prior attack).length == 0
-- The thief uses the owner's key: one key was promised, and it signed both versions.
#guard prior.nextKeys == [11] && verifiedSigners writer.event writer.signatures == [11] &&
  verifiedSigners attack.event attack.signatures == [11]

/-! The one key is not implied by the rest. With a promise of two keys, either of which is enough, the
writer and the second version can be signed by different keys and everything else still holds. -/
namespace TwoPromisedKeys

private def opening : SignedEvent :=
  signed { inception.event with nextKeys := [11, 14] } [11] roster
private def before : EventHistory := .inception opening roster
private def promise : Predecessor := before.predecessor
private def other : SignedEvent := signed { attack.event with keys := [14] } [14] []
private def tipUnder (rule : WitnessProfile) : Tip :=
  (EventHistory.rotation before writer).datum.tip KeyEncoding.symbolic 1 rule

#guard rotationValid promise writer && rotationValid promise other &&
  duplicityAt 1 1 ⟨1, promise, writer⟩ other
#guard accepts (tipUnder .abandoned) other && !accepts (tipUnder (.joint policy)) other
#guard other.event.cuts == promise.witnesses && other.event.adds == [] && other.receipts == [] &&
  other.event.witnessThreshold == 0
#guard promise.witnesses == roster && (tipUnder (.joint policy)).previous == some promise
-- Two keys were promised, and the two versions are signed by different ones.
#guard promise.nextKeys == [11, 14]
#guard verifiedSigners writer.event writer.signatures == [11] &&
  verifiedSigners other.event other.signatures == [14]

end TwoPromisedKeys

/-! ## The evidence and the registry's environment -/

/-- The checkpoint's reads, with one second version presented at the spent position. -/
def env (presented : SignedEvent) : SystemEnv := fun aid => { Checkpoint.Examples.env aid with
  inceptionOpening := { (Checkpoint.Examples.env aid).inceptionOpening with
    decodeEvidence := fun bytes => if bytes == [1] then some ⟨inception, roster⟩ else none }
  rotationWriter := fun subject _ _ target =>
    if subject != 11 then none
    else if target == 1 then some writer
    else if target == 2 then some owners else none
  presentedSpend := fun _ _ => some ⟨⟨105, 0⟩, ⟨spent (.joint policy), presented⟩⟩
  convictionContext := fun _ _ => some context
  convictionRival := fun _ _ => some presented }

/-- The registry environment of the registration's origin holds the same comparison as the
checkpoint spend: with another one the booking is refused. -/
def registryEnv : CardanoKeri.Registry.Env := { CardanoKeri.Registry.Examples.env with
  presentedConviction := fun aid => if aid = 11 then some ⟨⟨105, 0⟩, comparison⟩ else none }

open CardanoKeri.Registry.Examples (cfg registrationBooked registrationUnspent registrationTransaction
  registration registrationRequest)

private theorem registry_registration_booked :
    CardanoKeri.Registry.bookRegistration CardanoKeri.Registry.Examples.p registryEnv
      (CardanoKeri.Registry.Sys.init cfg) registration = .ok ({ deposited := 17 }, registrationBooked) :=
  CardanoKeri.Registry.Examples.registration_booked

private theorem registry_booked_registration_reachable :
    CardanoKeri.Registry.Reach CardanoKeri.Registry.Examples.p registryEnv cfg registrationBooked :=
  .next .init (action := .bookRegistration registration) registry_registration_booked

private theorem registry_registered_reachable :
    CardanoKeri.Registry.Reach CardanoKeri.Registry.Examples.p registryEnv cfg
      CardanoKeri.Registry.Examples.registered :=
  .next registry_booked_registration_reachable
    (action := .fold 0 cfg.applicationPolicy registrationUnspent registrationTransaction)
    CardanoKeri.Registry.Examples.registration_folded

private theorem registry_convicted :
    CardanoKeri.Registry.convictCkpt registryEnv CardanoKeri.Registry.Examples.registered 11 =
      .ok ({}, Checkpoint.Examples.registryCheckpointConvicted) := by rfl

private theorem registry_checkpoint_convicted_reachable :
    CardanoKeri.Registry.Reach CardanoKeri.Registry.Examples.p registryEnv cfg
      Checkpoint.Examples.registryCheckpointConvicted :=
  .next registry_registered_reachable (action := .convictCkpt 11) registry_convicted

private theorem registry_booked_reachable :
    CardanoKeri.Registry.Reach CardanoKeri.Registry.Examples.p registryEnv cfg
      Checkpoint.Examples.registryBooked :=
  .next registry_checkpoint_convicted_reachable
    (action := .bookTermination 11 7 1 CardanoKeri.Registry.Examples.termination)
    Checkpoint.Examples.registry_booked

def registrationReceipt :
    CardanoKeri.Registry.FoldReceipt CardanoKeri.Registry.Examples.p registryEnv cfg := {
  before := registrationBooked, after := CardanoKeri.Registry.Examples.registered,
  unspent := registrationUnspent, transaction := registrationTransaction,
  flow := { locked := [(11, 10)] }, reachable := registry_booked_registration_reachable,
  executed := CardanoKeri.Registry.Examples.registration_folded }

def completionReceipt :
    CardanoKeri.Registry.FoldReceipt CardanoKeri.Registry.Examples.p registryEnv cfg := {
  before := Checkpoint.Examples.registryBooked, after := CardanoKeri.Registry.Examples.keyTerminal,
  unspent := CardanoKeri.Registry.Examples.terminationUnspent,
  transaction := CardanoKeri.Registry.Examples.terminationTransaction,
  flow := {}, reachable := registry_booked_reachable,
  executed := Checkpoint.Examples.registry_folded }

/-! ## The journey -/

def origin : Origin := { Checkpoint.Examples.origin with environment := registryEnv, inception := history0 }

def registered : Sys := (Sys.init deployment (.joint policy)).installOrigin 11 (.checkpointLive live) origin
def rotated : Sys := registered.set 11 (.checkpointLive rotatedLive) (some history)

/-- The commitment to one second version: payee 7, eligible from slot 5. -/
def commitment (evidence : SignedEvent) : Commitment := { Checkpoint.Examples.commitment with evidence }

def committed (evidence : SignedEvent) : Sys :=
  { rotated with commitments := fun k =>
      if k = (commitment evidence).marker then some (commitment evidence) else rotated.commitments k }

def checkpointConvicted : Sys :=
  ((committed rival).set 11 (.checkpointConvicted rotatedLive.hash) none
    ((env rival 11).convictionSpend 1 1)).retire (commitment rival).marker

def association : PendingAssociation :=
  { Checkpoint.Examples.association with origin := origin }
def booked : Sys := checkpointConvicted.associate 11 association
def completed : Sys := booked.finish 11

-- Registration opens the witnessed inception; the advance is admitted under the bound.
#guard ((Sys.init deployment (.joint policy)).initialHistory (env rival 11) 11 (some 777)) == some history0
#guard registered.rotationHistory (env rival 11) 11 1 == some history
-- The conviction: the comparison is this registry's, the commitment is open, the guards pass.
#guard (committed rival).comparisonMatchesWriter (env rival 11) 11
#guard (committed rival).revealOpenB 11 (.convict 7 (commitment rival))
#guard (env rival 11).acceptsRival 1 1
#guard (stepFn p (env rival 11) (.convict 7 (commitment rival)) 5 (.checkpointLive rotatedLive)).map Prod.snd ==
  some (.checkpointConvicted rotatedLive.hash)
#guard bookingSharesConviction checkpointConvicted 11 origin ⟨105, 0⟩
#guard completed.leaves 11 == .keyTerminal
-- The count: three old receipts on each side, two witnesses on both, which is F + 1.
#guard (outgoing prior writer).length == 3 && (outgoing prior rival).length == 3 &&
  (commonWitnesses prior writer rival).length == 2

private theorem delivered_origin :
    DeliveredOrigin registrationReceipt registration 11 origin := by
  refine ⟨?_, rfl, rfl, rfl, rfl, rfl, rfl, rfl, ?_⟩
  · simp [registrationReceipt, Singular.foldMembers, Singular.foldMemberAt,
      CardanoKeri.Registry.Examples.registrationTransaction, CardanoKeri.Registry.Examples.registrationBooked,
      CardanoKeri.Registry.Sys.toWorld, CardanoKeri.Registry.Examples.registration,
      CardanoKeri.Registry.Examples.registrationRequest, Singular.foldWitnessInput]
  · exact ⟨1, CardanoKeri.Registry.Examples.carrierOutput, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem registered_step (presented : SignedEvent) :
    SysStep p (env presented) (Sys.init deployment (.joint policy)) registered := by
  have opened : (Sys.init deployment (.joint policy)).initialHistory (env rival 11) 11
      registration.request.datum = some origin.inception := by decide
  apply SysStep.register
  exact ⟨11, 1, 42, 5, { dregIn := 3, bIn := 2, poolIn := 5 }, .checkpointLive live,
    CardanoKeri.Registry.Examples.p, registryEnv, cfg, registrationReceipt, registration, origin,
    rfl, rfl, Step.register 1 42 5 (by decide), delivered_origin, ⟨by decide, opened⟩, rfl⟩

theorem rotated_step (presented : SignedEvent) : SysStep p (env presented) registered rotated := by
  have admitted : (registered.localWriter (env rival 11) 11 (.rotate 1 .keep 6)).isSome = true := by
    decide
  apply SysStep.local
  refine ⟨11, .rotate 1 .keep 6, 3, { hunter := some { addr := 6, pool := 1 } },
    .checkpointLive rotatedLive, ?_, ?_, ?_, rfl⟩
  · intro refund pool equal; cases equal
  · exact Step.rotateKeepPaid (env := env presented 11) (l := live) 3 1 6
      (show (env rival 11).rotationTo live.epoch live.sn 1 = true from by decide) (by decide) (by decide)
  · exact ⟨rfl, admitted⟩

theorem committed_step (environment : SystemEnv) (evidence : SignedEvent) :
    SysStep p environment rotated (committed evidence) := by
  apply SysStep.openCommitment
  refine ⟨commitment evidence, rfl, ⟨rfl, ?_⟩, rfl⟩
  show (5 : Nat) ≤ 20
  omega

theorem conviction_at_five :
    (ClosingEvent.convict 11 7 5).Occurs p (env rival) (committed rival) checkpointConvicted (commitment rival) := by
  refine ⟨
    { refund := some { addr := 42, b := 2, pool := 4 },
      convictor := some { addr := 7, dreg := 3 } },
    .checkpointConvicted rotatedLive.hash, ?_, ?_, ?_, rfl⟩
  · intro refund pool equal; cases equal
  · exact Step.convict 5 7 (commitment rival) (by decide) (by decide)
  · exact ⟨by unfold Sys.revealOpen; decide, rfl⟩

theorem checkpoint_convicted_step : SysStep p (env rival) (committed rival) checkpointConvicted :=
  ClosingEvent.system_step (event := .convict 11 7 5) conviction_at_five

theorem booked_step : SysStep p (env rival) checkpointConvicted booked := by
  refine .book ⟨11, rotatedLive.hash, origin, Checkpoint.Examples.registryCheckpointConvicted,
    Checkpoint.Examples.registryBooked, 7, 1, CardanoKeri.Registry.Examples.termination,
    { premium := some (7, 1), intoRequest := 3, bookingFee := 1 },
    Checkpoint.Examples.registryEntry, rfl, rfl, rfl, ?_, Checkpoint.Examples.registry_booked,
    rfl, rfl, rfl, ⟨rfl, rfl, by decide⟩, rfl⟩
  exact CardanoKeri.Registry.History.step
    (CardanoKeri.Registry.History.refl CardanoKeri.Registry.Examples.registered)
    (action := .convictCkpt 11) registry_convicted

theorem completed_step : SysStep p (env rival) booked completed :=
  SysStep.complete ⟨11, association, completionReceipt,
    ⟨rfl, rfl, rfl, CardanoKeri.Registry.History.refl _, rfl, rfl,
      Checkpoint.Examples.registryEntry, rfl, rfl, rfl, rfl⟩, rfl⟩

/-- Given a registry with F = 1 and four witnesses, when an identifier registers a witnessed
inception, advances with three receipts, and a second version with three receipts of the same roster
is committed and convicted, booked and folded, then its key is terminal. Two witnesses signed both
versions, which is F + 1 and the least possible. -/
theorem bounded_registry_conviction_reaches_the_terminal_key :
    ∃ edges final, SystemHistory p (env rival) deployment edges final ∧
      final.witnessProfile = .joint ⟨1⟩ ∧
      ∃ before after key previous version observed, (before, after) ∈ edges ∧
        ConvictionEdge p (env rival) 11 key before after ∧
        before.writers 11 = some (.rotation previous version) ∧
        (env rival 11).comparison key.epoch key.sn = some observed ∧
        (outgoing previous.predecessor version).length = 3 ∧
        (outgoing previous.predecessor observed.rival).length = 3 ∧
        (commonWitnesses previous.predecessor version observed.rival).length = 2 ∧
        final.leaves 11 = .keyTerminal := by
  have journey : SystemHistory p (env rival) deployment
      [(booked, completed), (checkpointConvicted, booked), (committed rival, checkpointConvicted), (rotated, committed rival),
        (registered, rotated), (Sys.init deployment (.joint policy), registered)] completed :=
    .step (.step (.step (.step (.step (.step (.init (.joint policy)) (registered_step rival))
      (rotated_step rival)) (committed_step _ rival)) checkpoint_convicted_step) booked_step) completed_step
  have edge : ConvictionEdge p (env rival) 11 rotatedLive.hash (committed rival) checkpointConvicted :=
    ⟨rotatedLive, 5, 7, commitment rival,
      { refund := some { addr := 42, b := 2, pool := 4 }, convictor := some { addr := 7, dreg := 3 } },
      rfl, rfl, Step.convict 5 7 (commitment rival) (by decide) (by decide),
      ⟨by unfold Sys.revealOpen; decide, by decide⟩, rfl⟩
  exact ⟨_, completed, journey, rfl, committed rival, checkpointConvicted, rotatedLive.hash, history0, writer,
    comparison, .tail _ (.tail _ (.head _)), edge, rfl, by decide, by decide, by decide, by decide, rfl⟩

/-! ## The owner advances while the short rival is presented -/

/-- The thief's commitment to the attack. -/
def pledge : Commitment := commitment attack

/-- The checkpoint after the owner's next rotation. -/
def nextLive : Live := ⟨2, 2, false, false, 1, 42, 3, false⟩

/-- Given the state after the writer's rotation with the thief's commitment open and everything a
conviction asks presented for the attack, then no conviction edge leaves that state, and the owner's
next rotation advances the identifier from it. -/
theorem owner_advances_while_the_short_rival_is_presented :
    SysReach p (env attack) (committed attack) ∧
    (committed attack).witnessProfile = .joint ⟨1⟩ ∧
    (committed attack).states 11 = .checkpointLive rotatedLive ∧
    (committed attack).writers 11 = some history ∧
    (env attack 11).presentedSpend rotatedLive.epoch rotatedLive.sn = some theAttack ∧
    (env attack 11).attestationMinted theAttack = true ∧
    (committed attack).comparisonMatchesWriter (env attack 11) 11 = true ∧
    (committed attack).revealOpen 11 (.convict 7 pledge) ∧
    pledge.entitles (env attack 11) rotatedLive 7 5 ∧
    rotationValid prior theAttack.comparison.rival = true ∧
    (∀ after, ¬ ConvictionEdge p (env attack) 11 rotatedLive.hash (committed attack) after) ∧
    ∃ next, LocalEventAt p (env attack) (committed attack) next 11 (.rotate 2 .keep 6) 5 ∧
      next.writers 11 = some (.rotation history owners) := by
  have reach : SysReach p (env attack) (committed attack) :=
    .step (.step (.step (.init deployment (.joint policy)) (registered_step attack))
      (rotated_step attack)) (committed_step _ attack)
  refine ⟨reach, rfl, rfl, rfl, rfl, by decide, by decide, by unfold Sys.revealOpen; decide,
    by decide, by decide, ?_, ?_⟩
  · intro after edge
    obtain ⟨live, now, payee, c, flow, present, _, step, _, _⟩ := edge
    change State.checkpointLive rotatedLive = State.checkpointLive live at present
    cases present
    have accepted := (T12_convict_exact p (env attack 11) step).2.2
    have refused : (env attack 11).acceptsRival rotatedLive.epoch rotatedLive.sn = false := by decide
    rw [refused] at accepted
    cases accepted
  · refine ⟨(committed attack).set 11 (.checkpointLive nextLive)
        ((committed attack).localWriter (env attack 11) 11 (.rotate 2 .keep 6)).join
        ((State.checkpointLive nextLive).producingSpend (env attack 11)), ?_, by decide⟩
    refine ⟨{ hunter := some { addr := 6, pool := 1 } }, .checkpointLive nextLive, ?_, ?_, ?_, rfl⟩
    · intro refund pool equal; cases equal
    · exact Step.rotateKeepPaid (l := rotatedLive) 5 2 6 (by rfl) (by decide) (by decide)
    · exact ⟨rfl, by decide⟩

#guard (env attack 11).presentedSpend rotatedLive.epoch rotatedLive.sn == some theAttack
#guard (env attack 11).attestationMinted theAttack
#guard (committed attack).comparisonMatchesWriter (env attack 11) 11
#guard (committed attack).revealOpenB 11 (.convict 7 pledge)
#guard decide (pledge.entitles (env attack 11) rotatedLive 7 5)
#guard rotationValid prior theAttack.comparison.rival
#guard !(env attack 11).acceptsRival rotatedLive.epoch rotatedLive.sn
#guard (stepFn p (env attack 11) (.convict 7 pledge) 5 (.checkpointLive rotatedLive)).isNone
#guard (committed attack).rotationHistory (env attack 11) 11 2 == some (.rotation history owners)
#guard (stepFn p (env attack 11) (.rotate 2 .keep 6) 5 (.checkpointLive rotatedLive)).isSome

/-! ## The same refusal in the claimed and the suspended form -/

section Forms
open Suspension (SState SEnv)
open Suspension.Scenarios (bet)

private def forms : List SState :=
  [.base (.checkpointLive rotatedLive), .checkpointClaimed rotatedLive bet, .checkpointSuspended rotatedLive bet.rotation]

private def reading (presented : SignedEvent) : SEnv := {
  env := env presented 11
  follows := fun _ _ _ => false
  opensNext := fun _ _ _ => false
  signed := fun _ => false
  confirmation := fun _ _ _ => none }

private def convicts (presented : SignedEvent) (state : SState) : Bool :=
  (Suspension.stepFn Suspension.Scenarios.p (reading presented)
    (.base (.convict 7 (commitment presented))) 5 state).isSome

-- A comparison is presented, minted, with a commitment that entitles: the attack is refused in all
-- three forms, and the rival with the quorum is accepted in all three.
#guard decide ((commitment attack).entitles (env attack 11) rotatedLive 7 5)
#guard forms.map (convicts attack) == [false, false, false]
#guard forms.map (convicts rival) == [true, true, true]

end Forms

/-! ## A forged rotation that a claim published

The checkpoint is still at the inception. The owner has rotated in KERI (`writer`). A thief who holds
the promised key signs a second rotation at the same number and claims it, which puts it on the chain.
The suspension machine names a rotation by its number and a digest numeral, 20 for the owner's and 21
for the forged one; a conviction is given the event itself. -/

section ForgedClaim
open Suspension (SParams SState SEnv SAction Rotation)

/-- A second version of the rotation with one witness, 12, on both. -/
def oneDoubleSigner : SignedEvent :=
  signed { writer.event with extension := [98], eventDigest := "witnessed/one-double-signer" }
    [11] [12, 13]

private def claimParams : SParams := ⟨p, 3, 11, 7, Nat.succ_pos _, Nat.succ_pos _, by decide⟩
private def owned : Rotation := ⟨1, 20⟩
private def forged : Rotation := ⟨1, 21⟩
private def following : Rotation := ⟨2, 30⟩

private def claiming (presented : SignedEvent) : SEnv := {
  env := env presented 11
  follows := fun _ _ _ => false
  opensNext := fun epoch sn r =>
    (epoch == 0 && sn == 0 && (r == owned || r == forged)) ||
      (epoch == 1 && sn == 1 && r == following)
  signed := fun r => r == owned || r == forged || r == following
  confirmation := fun epoch sn target =>
    if epoch == 0 && sn == 0 && target == 1 then some (20, 1)
    else if epoch == 1 && sn == 1 && target == 2 then some (30, 4)
    else none }

private def answered : List (Nat × SAction) := [(2, .suspend forged 4), (3, .refute owned 2)]

private def claimedRun (presented : SignedEvent) : Option SState :=
  Suspension.replay claimParams (claiming presented) 0 (.base (.checkpointLive live)) answered

private def later (presented : SignedEvent) (action : Action) : Option SState :=
  (Suspension.stepFn claimParams (claiming presented) (.base action) 5
    (.base (.checkpointLive rotatedLive))).map Prod.snd

/-- Given the registry with F = 1, a checkpoint still at the inception and a thief who holds the
promised key, when the thief claims a second version at the owner's number and the owner's confirmed
rotation refutes the claim, then the published second version convicts nothing while only one witness
signed both, and the owner's next rotation advances the identifier. A second version with two
witnesses on both, which is more than F, convicts. For every history of a registry with a bound this is
`bounded_registry_has_no_conviction_when_at_most_F_signed_both`. -/
theorem forged_rotation_of_a_refuted_claim_convicts_only_past_the_bound :
    claimedRun oneDoubleSigner = some (.base (.checkpointLive rotatedLive)) ∧
    later oneDoubleSigner (.convict 7 (commitment oneDoubleSigner)) = none ∧
    (later oneDoubleSigner (.rotate 2 .keep 6)).isSome = true ∧
    claimedRun rival = some (.base (.checkpointLive rotatedLive)) ∧
    later rival (.convict 7 (commitment rival)) =
      some (.base (.checkpointConvicted rotatedLive.hash)) ∧
    (commonWitnesses prior writer oneDoubleSigner).length = 1 ∧
    (commonWitnesses prior writer rival).length = 2 := by
  decide

end ForgedClaim

/-! ## A registry without a bound -/

/-- Given a registry without a fault bound, when the journey of the lifecycle examples runs, then a
conviction is reached in which no witness signed both versions. Such a registry does not protect its
identifiers. -/
theorem unbounded_registry_reaches_conviction_without_a_common_witness :
    ∃ previous version observed, SysReach p Checkpoint.Examples.env Checkpoint.Examples.committed ∧
      Checkpoint.Examples.committed.witnessProfile = .abandoned ∧
      ConvictionEdge p Checkpoint.Examples.env 11 rotatedLive.hash Checkpoint.Examples.committed
        Checkpoint.Examples.checkpointConvicted ∧
      Checkpoint.Examples.committed.writers 11 = some (.rotation previous version) ∧
      (Checkpoint.Examples.env 11).comparison rotatedLive.hash.epoch rotatedLive.hash.sn = some observed ∧
      commonWitnesses previous.predecessor version observed.rival = [] := by
  have reach : SysReach p Checkpoint.Examples.env Checkpoint.Examples.committed :=
    .step (.step (.step (.init deployment) Checkpoint.Examples.registered_step)
      Checkpoint.Examples.rotated_step) Checkpoint.Examples.committed_step
  have edge : ConvictionEdge p Checkpoint.Examples.env 11 rotatedLive.hash Checkpoint.Examples.committed
      Checkpoint.Examples.checkpointConvicted :=
    ⟨rotatedLive, 5, 7, Checkpoint.Examples.commitment,
      { refund := some { addr := 42, b := 2, pool := 4 }, convictor := some { addr := 7, dreg := 3 } },
      rfl, rfl, Step.convict 5 7 Checkpoint.Examples.commitment (by decide) (by decide),
      ⟨by unfold Sys.revealOpen; decide, by decide⟩, rfl⟩
  exact ⟨Checkpoint.Examples.origin.inception, writerFixture 11 1 .rotation,
    CheckpointConviction.Fixtures.comparison 11 1 1, reach, rfl, edge, rfl, by decide, by decide⟩

#guard Checkpoint.Examples.committed.witnessProfile == .abandoned
#guard (Checkpoint.Examples.env 11).acceptsRival 1 1
#guard match Checkpoint.Examples.committed.writers 11,
    (Checkpoint.Examples.env 11).comparison 1 1 with
  | some (.rotation previous version), some observed =>
    commonWitnesses previous.predecessor version observed.rival == []
  | _, _ => false

-- An inception at the spent position, with everything else as the second version has it, is refused:
-- a rival is a rotation.
def inceptionAsRival : SignedEvent :=
  signed { rival.event with kind := .inception } [11] [11, 12, 13]

#guard !accepts (spent (.joint policy)) inceptionAsRival && !accepts (spent .abandoned) inceptionAsRival

/-! ## Five witnesses

With four witnesses F = 0 and F = 1 ask the same three receipts. With five they ask three and four, so
a comparison that states another bound is seen. The same registry rule judges the advance that cuts
all five and has receipts of three of them and of one new witness. -/
namespace FiveWitnesses

def pool : List Nat := [10, 11, 12, 13, 14]
def inception : SignedEvent := signed (event 0 .inception 2 "witnessed/five/inception") [11] pool
def history0 : EventHistory := .inception inception pool
/-- The writer's rotation: receipts of 10, 11, 12 and 13, the four that F = 1 asks of five. -/
def writer : SignedEvent := signed (event 1 .rotation 2 "witnessed/five/writer") [11] [10, 11, 12, 13]
def history : EventHistory := .rotation history0 writer
/-- A second version with three receipts of the old roster. -/
def rival : SignedEvent :=
  signed { writer.event with extension := [99], eventDigest := "witnessed/five/rival" } [11] [12, 13, 14]
/-- The advance of `JointWitnessSystemStories`: the five are cut and three added, with receipts of
three old witnesses and one new. -/
def handover : SignedEvent :=
  signed { writer.event with
    cuts := pool, adds := [20, 21, 22], witnessThreshold := 1,
    eventDigest := "witnessed/five/handover" } [11] [10, 11, 12, 20]

def spent (rule : WitnessProfile) : Tip := history.datum.tip KeyEncoding.symbolic 1 rule

/-- One second version presented with a tip that states `stated` as its registry's rule. -/
def env (presented : SignedEvent) (stated : WitnessProfile) : SystemEnv := fun aid =>
  { ConvictionQuorum.env presented aid with
    presentedSpend := fun _ _ => some ⟨⟨105, 0⟩, ⟨spent stated, presented⟩⟩
    convictionContext := fun _ _ => some ⟨1, history0.predecessor, writer⟩ }

def registered : Sys := (Sys.init deployment (.joint policy)).installOrigin 11 (.checkpointLive live)
  { origin with inception := history0 }
def rotated : Sys := registered.set 11 (.checkpointLive rotatedLive) (some history)
def committed : Sys :=
  { rotated with commitments := fun k =>
      if k = (commitment rival).marker then some (commitment rival) else rotated.commitments k }

#guard Policy.required ⟨0⟩ pool.length == 3 && policy.required pool.length == 4
#guard JointWitnessRotation.accepts policy history0.predecessor writer
#guard (outgoing history0.predecessor rival).length == 3
#guard !accepts (spent (.joint policy)) rival && accepts (spent (.joint ⟨0⟩)) rival
-- With the registry's own rule in the tip the comparison is this registry's, and the rival is refused.
#guard committed.comparisonMatchesWriter (env rival (.joint policy) 11) 11
#guard !(env rival (.joint policy) 11).acceptsRival 1 1
-- With F = 0 in the tip the writer, the mint and the commitment all still match, and three receipts
-- are enough for the tip: the system refuses the tip.
#guard committed.revealOpenB 11 (.convict 7 (commitment rival))
#guard (env rival (.joint ⟨0⟩) 11).acceptsRival 1 1
#guard !committed.comparisonMatchesWriter (env rival (.joint ⟨0⟩) 11) 11
#guard (committed.localWriter (env rival (.joint ⟨0⟩) 11) 11 (.convict 7 (commitment rival))).isNone
-- The advance is refused under the registry's bound.
#guard (registered.rotationHistory { env rival (.joint policy) 11 with
  rotationWriter := fun _ _ _ _ => some handover } 11 1).isNone

end FiveWitnesses

/-! ## Identifier kinds -/

open Application.InceptionPrefix (kindOf)

-- The identifier of the journey above is a digest, code E.
#guard kindOf (env rival 11).inceptionOpening.prefixCode 11 == some .selfAddressing

/-- The checkpoint's reads for an identifier of the given code, opening the given inception. -/
def readsOf (code : String) (opened : SignedEvent) (witnesses : List Nat) : Env :=
  { env rival 11 with inceptionOpening := { (env rival 11).inceptionOpening with
      prefixCode := fun subject => if subject == 11 then some code else none
      decodeEvidence := fun bytes => if bytes == [1] then some ⟨opened, witnesses⟩ else none } }

/-- The inception of a key that cannot rotate: its own key, no next key, no witness, no seal. -/
def fixedKey : SignedEvent :=
  signed ⟨11, 0, .inception, 0, [11], .count 1, [], .count 0, [], [], 0, [], "fixed/inception"⟩ [11] []
def fixedKeyWitnessed : SignedEvent :=
  signed { fixedKey.event with witnessThreshold := 3 } [11] [10, 11, 12]
def fixedKeyPromising : SignedEvent :=
  signed { fixedKey.event with nextKeys := [11], nextThreshold := .count 1 } [11] []

#guard ((Sys.init deployment).initialHistory (readsOf "B" fixedKey []) 11 (some 777)).isSome
#guard ((Sys.init deployment (.joint policy)).initialHistory (readsOf "B" fixedKey []) 11 (some 777)).isNone
#guard ((Sys.init deployment (.joint policy)).initialHistory
  (readsOf "B" fixedKeyWitnessed roster) 11 (some 777)).isNone
#guard ((Sys.init deployment).initialHistory (readsOf "B" fixedKeyPromising []) 11 (some 777)).isNone
-- The same witnessed inception opens under the bound with code E: only the code refuses it with B.
#guard ((Sys.init deployment (.joint policy)).initialHistory
  (readsOf "E" fixedKeyWitnessed roster) 11 (some 777)).isSome
-- A key that can rotate is refused, with a bound or without (issue 1006).
#guard ((Sys.init deployment (.joint policy)).initialHistory
  (readsOf "D" fixedKeyWitnessed roster) 11 (some 777)).isNone
#guard ((Sys.init deployment).initialHistory (readsOf "D" fixedKey []) 11 (some 777)).isNone

def fixedKeyOrigin : Origin := { origin with inception := .inception fixedKey [] }
def fixedKeyRegistered : Sys :=
  (Sys.init deployment).installOrigin 11 (.checkpointLive live) fixedKeyOrigin

/-- Given a registry without a bound, then a checkpoint of a key that cannot rotate is reachable, so
`nontransferable_is_never_convicted` speaks of checkpoints that exist. -/
theorem fixed_key_checkpoint_is_reachable :
    SysReach p (fun _ => readsOf "B" fixedKey []) fixedKeyRegistered ∧
    fixedKeyRegistered.states 11 = .checkpointLive live ∧
    kindOf (readsOf "B" fixedKey []).inceptionOpening.prefixCode 11 = some (.basic false) := by
  refine ⟨.step (.init deployment) ?_, rfl, by decide⟩
  have opened : (Sys.init deployment).initialHistory (readsOf "B" fixedKey []) 11
      registration.request.datum = some fixedKeyOrigin.inception := by decide
  apply SysStep.register
  exact ⟨11, 1, 42, 5, { dregIn := 3, bIn := 2, poolIn := 5 }, .checkpointLive live,
    CardanoKeri.Registry.Examples.p, registryEnv, cfg, registrationReceipt, registration, fixedKeyOrigin,
    rfl, rfl, Step.register 1 42 5 (by decide), delivered_origin, ⟨by decide, opened⟩, rfl⟩

/-! The judgment of a conviction, on that checkpoint. A second inception of the same key, signed by it,
is committed and presented with the checkpoint's own tip. Every other condition of a conviction edge
holds: the comparison is this registry's, the commitment is open and entitles. Only the rival's
judgment refuses it. -/
def secondInception : SignedEvent :=
  signed { fixedKey.event with extension := [1], eventDigest := "fixed/second" } [11] []
def fixedKeyTip : Tip := (EventHistory.inception fixedKey []).datum.tip KeyEncoding.symbolic 0 .abandoned
def fixedKeyEnv : Env := { readsOf "B" fixedKey [] with
  presentedSpend := fun _ _ => some ⟨⟨105, 0⟩, ⟨fixedKeyTip, secondInception⟩⟩ }
def fixedKeyCommitment : Commitment := { commitment secondInception with keyState := live.hash }
def fixedKeyCommitted : Sys :=
  { fixedKeyRegistered with commitments := fun k =>
      if k = fixedKeyCommitment.marker then some fixedKeyCommitment else fixedKeyRegistered.commitments k }

#guard fixedKeyCommitted.comparisonMatchesWriter fixedKeyEnv 11
#guard fixedKeyCommitted.revealOpenB 11 (.convict 7 fixedKeyCommitment)
#guard decide (fixedKeyCommitment.entitles fixedKeyEnv live 7 5)
#guard !fixedKeyEnv.acceptsRival live.epoch live.sn
#guard (stepFn p fixedKeyEnv (.convict 7 fixedKeyCommitment) 5 (.checkpointLive live)).isNone

end CardanoKeri.Checkpoint.ConvictionQuorum
