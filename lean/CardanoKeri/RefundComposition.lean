import CardanoKeri.ApplicationCustodyHistory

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
request's value less the tip) and every checkpoint spend it carries, each a
`CarrierHistory.spend` edge whose transaction is this one (`CarriedSpend`). -/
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

/-- A carried spend is a `CarrierHistory.spend` edge: its history, extended by
this transaction, is a carrier history of the successor output. -/
theorem CarriedSpend.history {i : Interpretation} {w w' : CandidateWorld} {tx : Transaction w w'}
    (s : CarriedSpend i tx) :
    CarrierHistory s.p s.env i s.token s.aid ((s.before, s.after, s.out) :: s.edges) s.after w' s.out :=
  .spend s.past tx s.input s.created s.datum s.ordinary s.executed s.openMarker s.writer s.updated

/-- The system a carried spend leaves is reachable from the deployment. -/
theorem CarriedSpend.reachable {i : Interpretation} {w w' : CandidateWorld} {tx : Transaction w w'}
    (s : CarriedSpend i tx) : SysReach s.p s.env s.after :=
  carrier_reachable s.history

/-- The output reference a carried spend consumes. -/
def CarriedSpend.spent {i : Interpretation} {w w' : CandidateWorld} {tx : Transaction w w'}
    (s : CarriedSpend i tx) : Singular.OutRef :=
  s.old.reference

/-! ## What a transaction owes an address -/

/-- What one payment carries, all three components together. -/
def paymentTotal (q : Checkpoint.Payment) : Nat := q.dreg + q.b + q.pool

/-- The payments a flow makes, to the refund address, the hunter and the
convictor. -/
def flowPayments (flow : Checkpoint.Flow) : List Checkpoint.Payment :=
  [flow.refund, flow.hunter, flow.convictor].filterMap id

/-- What one checkpoint spend's flow owes an address. -/
def flowOwed (flow : Checkpoint.Flow) (address : Checkpoint.Addr) : Nat :=
  (((flowPayments flow).filter fun q => q.addr == address).map paymentTotal).sum

/-- What the application's return actions owe an address, the address a request
names read in the form a checkpoint flow names it (`requiredRefunds` lists, for
each return, its refund address and what it owes). -/
def returnsOwed (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (address : Checkpoint.Addr) : Nat :=
  (((requiredRefunds i release o).filter fun entry => i.refundTo entry.1 == some address).map (·.2)).sum

/-- What the whole transaction owes an address over all its steps: every
return action of the application and the flow of every checkpoint spend it
carries. -/
def owedInTransaction (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (flows : List Checkpoint.Flow) (address : Checkpoint.Addr) : Nat :=
  returnsOwed i release o address + (flows.map (flowOwed · address)).sum

/-- What the transaction's outputs pay an address: the lovelace of every output
whose credential reads, through the interpretation, as that address. For a
credential the interpretation reads as the address, this is at least
`Application.paidTo` of that credential. -/
def paidToAddress (i : Interpretation) (outputs : List ObservedOutput)
    (address : Checkpoint.Addr) : Nat :=
  ((outputs.filter fun x => i.refundTo x.credential == some address).map (·.lovelace)).sum

/-- The addresses some step of the transaction owes a payment. -/
def owedAddresses (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (flows : List Checkpoint.Flow) : List Checkpoint.Addr :=
  (flows.flatMap fun flow => (flowPayments flow).map (·.addr)) ++
    (requiredRefunds i release o).filterMap fun entry => i.refundTo entry.1

/-! ## The composed guarantee -/

/-- **composed-refunds-paid.** Every address some step of the transaction owes a
payment is paid, by the transaction's outputs, at least the sum of what all its
steps owe it: the returns the application names and the flow of every
checkpoint spend, together. -/
def ComposedRefundsPaid (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (flows : List Checkpoint.Flow) : Prop :=
  ∀ address, owedInTransaction i release o flows address ≤ paidToAddress i o.outputs address

/-- The executable mirror of `ComposedRefundsPaid`, checked at the addresses some
step owes (every other address is owed nothing). -/
def composedRefundsPaidB (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (flows : List Checkpoint.Flow) : Bool :=
  (owedAddresses i release o flows).all fun address =>
    decide (owedInTransaction i release o flows address ≤ paidToAddress i o.outputs address)

end CardanoKeri.Application.Custody
