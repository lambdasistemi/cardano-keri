import CardanoKeri.ApplicationCustodyHistory
import CardanoKeri.CheckpointSuspensionDatum

/-! # What one transaction owes an address across all its steps

The application's return actions and the checkpoint spends of one transaction are
stated one step at a time: `Application.moneyRouted` sums what the returns it
names owe each credential, and the checkpoint model's `Flow` states what each
checkpoint spend pays. Nothing composes the two. This module states what a
transaction owes an address over all its steps, and what its outputs pay it, so
that the composed guarantee can be written down over every transaction the model
accepts. It states no repair: a statement of what must hold, nothing about how.

An address is compared in the form a checkpoint flow names it, `Checkpoint.Addr`.
The interpretation's `refundTo` is the bridge in both directions the model
already uses: a request's refund address is read in that form when its
checkpoint is booked (`initialStateDatum`), and an output's credential is read in
that form to ask what the output pays. A credential with no such form is not in
the comparison; the application's own per-credential check still binds it.

The steps a transaction carries are the application's actions
(`Application.requiredRefunds`: a request return owes its refund address the
request's value less the tip), every checkpoint spend it carries, each a
`CarrierHistory.spend` edge whose transaction is this one (`CarriedSpend`), and every spend of
the suspended machine it carries (`CarriedSuspension`): a claim, a refutation, a settlement, a
lift or a conviction of a claimed or suspended checkpoint. A suspension step owes what its flow
pays, including the settlement's payment to the claimant and the stake it returns. -/
namespace CardanoKeri.Application.Custody

open SingularApplicationHeld
open Singular (TokenId)
open Checkpoint

/-! ## The steps a transaction carries -/

/-- One checkpoint spend a transaction carries: the arguments of
`CarrierHistory.spend` for this very transaction, with the parameters and system
environment of the checkpoint it spends (a transaction may carry spends of
checkpoints of several releases, each under its own). The spent output is the
head of a carrier history reachable from the deployment, the successor is the
output the spend creates, and `flow` is the step's own flow. -/
structure CarriedSpend (i : Interpretation) {w w' : CandidateWorld} (tx : Transaction w w') where
  p : Checkpoint.Params
  env : SystemEnv
  token : TokenId
  aid : AID
  edges : List (Sys × Sys × ObservedOutput)
  before : Sys
  after : Sys
  old : ObservedOutput
  out : ObservedOutput
  action : Checkpoint.Action
  now : Slot
  flow : Checkpoint.Flow
  state : Checkpoint.State
  past : CarrierHistory p env i token aid edges before w old
  input : namedInput tx.observation old.reference = some old
  created : tx.creates out ∧ AdvanceCorrespondence (env aid) action (before.states aid) old tx.observation ∧
    ∀ key, state = .terminationPending key →
      ((env aid).convictionSpend key.epoch key.sn).map Registry.Conviction.output = some out.reference ∧
      (env aid).convictionReads.corresponds old.reference out.reference old.credential tx.observation.assets
  datum : Carries i token aid out state
  ordinary : ∀ refund pool, action ≠ .register refund pool
  executed : Step p (env aid) action now (before.states aid) flow state
  openMarker : before.revealOpen aid action
  writer : (before.localWriter (env aid) aid action).isSome = true
  updated : after = (before.set aid state (before.localWriter (env aid) aid action).join
    (state.producingSpend (env aid))).retireRevealed action
  paid : FlowPaid i tx.observation.outputs old.reference flow
  atScript : ∀ target op payee, action = .rotate target op payee → SuccessorAtScript old out
  holdsState : ∀ target op payee, action = .rotate target op payee →
    ∃ origin, before.origins aid = some origin ∧
      SuccessorHoldsItsState p origin.parameters token state out

/-- A carried spend is a `CarrierHistory.spend` edge: its history, extended by
this transaction, is a carrier history of the successor output. -/
theorem CarriedSpend.history {i : Interpretation} {w w' : CandidateWorld} {tx : Transaction w w'}
    (s : CarriedSpend i tx) :
    CarrierHistory s.p s.env i s.token s.aid ((s.before, s.after, s.out) :: s.edges) s.after w' s.out :=
  .spend s.past tx s.input s.created s.datum s.ordinary s.executed s.openMarker s.writer s.updated s.paid s.atScript
    s.holdsState

/-- The system a carried spend leaves is reachable from the deployment. -/
theorem CarriedSpend.reachable {i : Interpretation} {w w' : CandidateWorld} {tx : Transaction w w'}
    (s : CarriedSpend i tx) : SysReach s.p s.env s.after :=
  carrier_reachable s.history

/-- The output reference a carried spend consumes. -/
def CarriedSpend.spent {i : Interpretation} {w w' : CandidateWorld} {tx : Transaction w w'}
    (s : CarriedSpend i tx) : Singular.OutRef :=
  s.old.reference

/-- The actions of the suspended machine the checkpoint validator realizes through `validate_advance`:
the ordinary rotation of an ordinary or a claimed checkpoint, the refutation of a claim by its own rotation
or by an earlier one, and the lift of a suspension (`checkpoint_register.ak`: the `Advance` and
`RefuteEarlier` redeemers). Each ends in an ordinary checkpoint, whose successor output the validator
checks. -/
def _root_.CardanoKeri.Checkpoint.Suspension.SAction.advances : Suspension.SAction → Bool
  | .base (.rotate ..) | .refute .. | .lift .. | .refuteEarlier .. => true
  | _ => false

/-- **The spent output of an advance holds its state.** The spent output holds the minimum ADA of the registry
terms and what its state holds: the deposit, the bond unless frozen or settled, the pool and the stake of a
claim. It is the amount the validator reads the pool of the successor from (`with_value` of the spent output,
less `stake_of(recorded)`). -/
def SpentHoldsItsState (p : Suspension.SParams) (rp : CardanoKeri.Registry.Params)
    (before : Suspension.SState) (old : ObservedOutput) : Prop :=
  old.lovelace = rp.Mc + before.held p

instance (p : Suspension.SParams) (rp : CardanoKeri.Registry.Params) (before : Suspension.SState)
    (old : ObservedOutput) : Decidable (SpentHoldsItsState p rp before old) := by
  unfold SpentHoldsItsState; infer_instance

/-- One spend of the suspended machine a transaction carries (`Checkpoint.Suspension.stepFn`).
The state it spends is reachable in the machine, the output it spends is an input of this
transaction whose datum records the datum facts of that state
(`CheckpointSuspensionDatum.datumFacts`: the pool is held in the value, not recorded), and `flow`
is what the step pays. The machine is
reachable on its own history (`Suspension.Reachable`): the model has no system whose checkpoint
state is the suspended machine's, so a suspension spend is not an edge of `CarrierHistory`. -/
structure CarriedSuspension (i : Interpretation) {w w' : CandidateWorld}
    (tx : Transaction w w') where
  p : Suspension.SParams
  e : Suspension.SEnv
  aid : AID
  before : Suspension.SState
  old : ObservedOutput
  action : Suspension.SAction
  now : Slot
  flow : Suspension.SFlow
  after : Suspension.SState
  past : Suspension.Reachable p e before
  input : namedInput tx.observation old.reference = some old
  datum : ∃ raw, old.datum = OutputDatum.application raw ∧
    i.decodeRecorded raw = some (aid, CheckpointSuspensionDatum.datumFacts before)
  executed : Suspension.stepFn p e action now before = some (flow, after)
  token : TokenId
  /-- The registry terms of the deployment of the spent script (`Interpretation.deployedAt`). -/
  rp : CardanoKeri.Registry.Params
  /-- The registry of the deployment of the spent script: the identifier's token is the one this registry's
  policy and the identifier's name give (`activeAsset`). -/
  registry : TokenId
  paid : SFlowPaid i tx.observation.outputs old.reference flow
  /-- **The successor of an advance of the suspended machine.** The parameters the step runs under, the
  registry and its terms and the parameters of the suspended machine, are those of the deployment of the
  spent script (`Interpretation.deployedAt`, the validator's own parameters, `checkpoint_register.ak:140-143`):
  the transaction chooses none of them. The spent output holds its state (`SpentHoldsItsState`). The token is
  the identifier's active token, the one the registry policy and the identifier's name give
  (`active_token_name`), and the spent output holds one of it (`checkpoint_register.ak:426-427`). The
  transaction creates the successor, which carries that token and the ordinary datum of
  the state the step reaches, sits at the script of the spent output with no stake credential, and holds exactly
  the lovelace of that state and the token alone (`validate_advance`). -/
  successor : action.advances = true →
    i.deployedAt old.credential = some ⟨registry, rp, p⟩ ∧
    token = activeAsset i.hash i.code registry (i.keyOf aid) ∧ quantity old token = 1 ∧
    SpentHoldsItsState p rp before old ∧
    ∃ out, tx.creates out ∧ Carries i token aid out after.checkpoint ∧
      SuccessorAtScript old out ∧ SuccessorHoldsItsState p.base rp token after.checkpoint out

/-- The output reference a carried suspension spend consumes. -/
def CarriedSuspension.spent {i : Interpretation} {w w' : CandidateWorld} {tx : Transaction w w'}
    (s : CarriedSuspension i tx) : Singular.OutRef :=
  s.old.reference

/-- The flow a carried ordinary spend contributes to the composed guarantee: its own flow, with no
stake. -/
def CarriedSpend.step {i : Interpretation} {w w' : CandidateWorld} {tx : Transaction w w'}
    (s : CarriedSpend i tx) : Suspension.SFlow :=
  { base := s.flow }

/-! ## What a transaction owes an address -/

/-- What the application's return actions owe an address, the address a request
names read in the form a checkpoint flow names it (`requiredRefunds` lists, for
each return, its refund address and what it owes). -/
def returnsOwed (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (address : Checkpoint.Addr) : Nat :=
  (((requiredRefunds i release o).filter fun entry => i.refundTo entry.1 == some address).map (·.2)).sum

/-- What the whole transaction owes an address over all its steps: every
return action of the application and the flow of every checkpoint spend it
carries, ordinary or of the suspended machine. -/
def owedInTransaction (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (flows : List Suspension.SFlow) (address : Checkpoint.Addr) : Nat :=
  returnsOwed i release o address + (flows.map (sflowOwed · address)).sum

/-- What the transaction's outputs pay an address: the lovelace of every output
whose credential reads, through the interpretation, as that address. For a
credential the interpretation reads as the address, this is at least
`Application.paidTo` of that credential. -/
def paidToAddress (i : Interpretation) (outputs : List ObservedOutput)
    (address : Checkpoint.Addr) : Nat :=
  ((outputs.filter fun x => i.refundTo x.credential == some address).map (·.lovelace)).sum

/-- The addresses a flow of the suspended machine pays: its three payments and the stake it
returns. -/
def sflowAddresses (flow : Suspension.SFlow) : List Checkpoint.Addr :=
  (flowPayments flow.base).map (·.addr) ++ (flow.stakeOut.map (·.1)).toList

/-- The addresses some step of the transaction owes a payment. -/
def owedAddresses (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (flows : List Suspension.SFlow) : List Checkpoint.Addr :=
  (flows.flatMap sflowAddresses) ++
    (requiredRefunds i release o).filterMap fun entry => i.refundTo entry.1

/-! ## The composed guarantee -/

/-- **composed-refunds-paid.** Every address some step of the transaction owes a
payment is paid, by the transaction's outputs, at least the sum of what all its
steps owe it: the returns the application names and the flow of every
checkpoint spend, ordinary or of the suspended machine, together. -/
def ComposedRefundsPaid (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (flows : List Suspension.SFlow) : Prop :=
  ∀ address, owedInTransaction i release o flows address ≤ paidToAddress i o.outputs address

/-- The executable mirror of `ComposedRefundsPaid`, checked at the addresses some
step owes (every other address is owed nothing). -/
def composedRefundsPaidB (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (flows : List Suspension.SFlow) : Bool :=
  (owedAddresses i release o flows).all fun address =>
    decide (owedInTransaction i release o flows address ≤ paidToAddress i o.outputs address)

end CardanoKeri.Application.Custody
