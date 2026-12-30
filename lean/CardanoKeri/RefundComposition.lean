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
  edge : SpendEdge p env i token aid tx before after old out action now flow state

/-- A carried spend is a `CarrierHistory.spend` edge: its history, extended by
this transaction, is a carrier history of the successor output. -/
theorem CarriedSpend.history {i : Interpretation} {w w' : CandidateWorld} {tx : Transaction w w'}
    (s : CarriedSpend i tx) :
    CarrierHistory s.p s.env i s.token s.aid ((s.before, s.after, s.out) :: s.edges) s.after w' s.out :=
  .spend s.past tx s.edge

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
`RefuteEarlier` redeemers). Each ends in a checkpoint with nothing recorded, whose successor output the validator
checks. -/
def _root_.CardanoKeri.Checkpoint.Suspension.SAction.advances : Suspension.SAction → Bool
  | .base (.rotate ..) | .refute .. | .lift .. | .refuteEarlier .. => true
  | _ => false

/-- **The actions whose redeemer names the index of the successor output** (`successor_index` in
`checkpoint_register.ak`): every advance, the freeze, the suspension and the settlement. A conviction
and a top-up name none and find their successor by the token and the address. Every constructor is
named. -/
def _root_.CardanoKeri.Checkpoint.Suspension.SAction.namesSuccessor : Suspension.SAction → Bool
  | .base (.register ..) => false
  | .base (.rotate ..) => true
  | .base .poison => false
  | .base (.freeze ..) => true
  | .base (.topUp ..) => false
  | .base (.convict ..) => false
  | .suspend .. => true
  | .refute .. => true
  | .settle => true
  | .lift .. => true
  | .refuteEarlier .. => true

/-- **The attestation a step of the suspended machine reads**: the ordinary action it runs and the
checkpoint it runs it on. The rotations of an ordinary or a claimed checkpoint, the refutations and
the lift read an advance; the freeze reads a freeze. The other steps read no attestation; the claim
a suspension mints is not modelled (issue 777). -/
def _root_.CardanoKeri.Checkpoint.Suspension.SAction.attestedSpend :
    Suspension.SAction → Suspension.SState → Option (Checkpoint.Action × Checkpoint.Live)
  | .base (.rotate target op who), .base (.checkpointLive l) => some (.rotate target op who, l)
  | .base (.freeze target hunter), .base (.checkpointLive l) => some (.freeze target hunter, l)
  | .base (.rotate target op who), .checkpointClaimed l _ => some (.rotate target op who, l)
  | .refute r who, .checkpointClaimed l _ => some (.rotate r.sn .keep who, l)
  | .refuteEarlier r who, .checkpointClaimed l _ => some (.rotate r.sn .keep who, l)
  | .lift r who, .checkpointSuspended l _ => some (.rotate r.sn .keep who, l)
  | _, _ => none

/-- **The number of redeemers a spend of a claimed checkpoint asks of its transaction**: 3 for its
rotation, a refutation and a refutation by an earlier rotation (`checkpoint_register.ak:515-523`: this
spend and the two attestations), 5 for its conviction (`:674-679`) and 1 for the settlement
(`:819`). No other spend asks for a number. -/
def _root_.CardanoKeri.Checkpoint.Suspension.SAction.redeemerCount :
    Suspension.SAction → Suspension.SState → Option Nat
  | .base (.rotate ..), .checkpointClaimed .. => some 3
  | .refute .., .checkpointClaimed .. => some 3
  | .refuteEarlier .., .checkpointClaimed .. => some 3
  | .base (.convict ..), .checkpointClaimed .. => some 5
  | .settle, .checkpointClaimed .. => some 1
  | _, _ => none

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

/-- **The actions of the suspended machine a checkpoint spend realizes**: those of the ordinary
machine the validator spends a checkpoint for (`Action.realizedBySpend`), the suspension, the
settlement, the refutation of a claim by its own rotation or by an earlier one, and the lift. A
registration spends no checkpoint and a poison has no redeemer (issue 341). Every constructor is named. -/
def _root_.CardanoKeri.Checkpoint.Suspension.SAction.realizedBySpend : Suspension.SAction → Bool
  | .base (.register ..) => false
  | .base (.rotate ..) => true
  | .base .poison => false
  | .base (.freeze ..) => true
  | .base (.topUp ..) => true
  | .base (.convict ..) => true
  | .suspend .. => true
  | .refute .. => true
  | .settle => true
  | .lift .. => true
  | .refuteEarlier .. => true

/-- **The output is the successor checkpoint in the state `state`.** It carries one unit of the token
and records the datum facts of the state: in an ordinary or convicted form as the observer reads a
checkpoint datum (`Carries`), in a claimed or suspended form as the suspended machine's datum reader
reads it (`Interpretation.decodeRecorded`). -/
def CarriesState (i : Interpretation) (token : TokenId) (aid : AID) (out : ObservedOutput) :
    Suspension.SState → Prop
  | .base state => Carries i token aid out state
  | state => quantity out token = 1 ∧ ∃ raw, out.datum = OutputDatum.application raw ∧
      i.decodeRecorded raw = some (aid, CheckpointSuspensionDatum.datumFacts state)

/-- **The output holds exactly `lovelace` and the one token.** -/
def HoldsExactly (lovelace : Nat) (token : TokenId) (out : ObservedOutput) : Prop :=
  out.lovelace = lovelace ∧ exactAssets out [(token, 1)] = true

instance (lovelace : Nat) (token : TokenId) (out : ObservedOutput) :
    Decidable (HoldsExactly lovelace token out) := by
  unfold HoldsExactly; infer_instance

/-- **What the successor of a step of the suspended machine holds**, and nothing but the one token
with it, by action. A rotation, a refutation and a lift: what the state reached holds. A suspension:
what the spent output holds and the stake. A settlement: what the spent output holds less the freeze
bond and the stake of the claim, written as a sum so that an under-funded spent output satisfies it
for no successor. A freeze, a top-up and a conviction: the minimum ADA and what the state reached
holds, a claim's stake included. -/
def SuccessorValue (p : Suspension.SParams) (rp : CardanoKeri.Registry.Params) (token : TokenId)
    (before after : Suspension.SState) (old : ObservedOutput) :
    Suspension.SAction → ObservedOutput → Prop
  | .base (.rotate ..), out | .refute .., out | .lift .., out | .refuteEarlier .., out =>
      SuccessorHoldsItsState p.base rp token after.withoutClaim out
  | .suspend .., out => HoldsExactly (old.lovelace + p.stake) token out
  | .settle, out => out.lovelace + p.base.B + before.stakeHeld = old.lovelace ∧
      exactAssets out [(token, 1)] = true
  | _, out => HoldsExactly (rp.Mc + after.held p) token out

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
  /-- The index the redeemer names for the successor output. An action that names none
  (`SAction.namesSuccessor`) does not read it. -/
  successorIndex : Nat
  past : Suspension.Reachable p e before
  input : namedInput tx.observation old.reference = some old
  datum : ∃ raw, old.datum = OutputDatum.application raw ∧
    i.decodeRecorded raw = some (aid, CheckpointSuspensionDatum.datumFacts before)
  executed : Suspension.stepFn p e action now before = some (flow, after)
  /-- An advance or a freeze reads the attestation of the step it runs, minted in this transaction,
  and the attestation names the index the redeemer names. -/
  attested : ∀ a l, action.attestedSpend before = some (a, l) →
    AdvanceCorrespondence (e.snapshot now) a (.checkpointLive l) old tx.observation successorIndex
  /-- A spend of a claimed checkpoint that rotates, refutes, convicts or settles is in a
  transaction of exactly its number of redeemers. -/
  redeemers : ∀ n, action.redeemerCount before = some n → tx.observation.redeemers = n
  token : TokenId
  /-- The registry terms of the deployment of the spent script (`Interpretation.deployedAt`). -/
  rp : CardanoKeri.Registry.Params
  /-- The registry of the deployment of the spent script: the identifier's token is the one this registry's
  policy and the identifier's name give (`activeAsset`). -/
  registry : TokenId
  paid : SFlowPaid i tx.observation.outputs old.reference flow
  /-- The spent output's script is deployed, and the parameters the step runs under, the registry and its
  terms and the parameters of the suspended machine, are those of that deployment
  (`Interpretation.deployedAt`, the validator's own parameters, `checkpoint_register.ak:140-143`): the
  transaction chooses none of them. -/
  spentDeployed : action.realizedBySpend = true → i.deployedAt old.credential = some ⟨registry, rp, p⟩
  spentUnstaked : action.realizedBySpend = true → old.stakingCredential = none
  /-- The token is the identifier's active token, the one the registry policy and the identifier's name
  give (`active_token_name`), and the spent output of an advance holds one of it
  (`checkpoint_register.ak:426-427`). -/
  tokenNamed : action.realizedBySpend = true →
    token = activeAsset i.hash i.code registry (i.keyOf aid) ∧ (action.advances = true → quantity old token = 1)
  /-- The spent output of an advance holds its state (`SpentHoldsItsState`). -/
  spentHolds : action.advances = true → SpentHoldsItsState p rp before old
  noMint : action.realizedBySpend = true → Assets.mintQty tx.observation.assets token = 0
  /-- **The successor.** The transaction creates it, in the state the step reaches (`CarriesState`),
  at the script of the spent output with no stake credential (a top-up is placed there by `scriptOutput`
  below), holding what `SuccessorValue` says. The successor of a conviction is the only output that holds
  the token, and the successor of a top-up is the only output at the script with no stake credential.

  A top-up is asked for no claim, and the two attestations of a conviction are modelled elsewhere. What
  is not modelled is the request of a suspension. -/
  successor : action.realizedBySpend = true → ∃ out, tx.creates out ∧
    CarriesState i token aid out after ∧
    (action.namesSuccessor = true → out.reference.index = successorIndex) ∧
    ((∀ amount, action ≠ .base (.topUp amount)) → SuccessorAtScript old out) ∧
    SuccessorValue p rp token before after old action out ∧
    (∀ payee commitment, action = .base (.convict payee commitment) →
      tokenHolders tx.observation token = [out]) ∧
    (∀ amount, action = .base (.topUp amount) → scriptOutputs tx.observation old.credential = [out])
  scriptInput : ∀ amount, action = .base (.topUp amount) →
    scriptInputs tx.observation old.credential = [old]
  /-- An advance of a claimed checkpoint, a refutation by its own rotation or by an earlier one, or the
  claimed checkpoint's own rotation, donates exactly the treasury amount of a refuted stake
  (`checkpoint_register.ak:520`). -/
  donation : ∀ live claim, before = .checkpointClaimed live claim → action.advances = true →
    tx.observation.donation = p.treasuryAmount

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
whose whole address has those ledger bytes. For a refund address with those
ledger bytes, this is at least what `Application.paidTo` counts for it. -/
def paidToAddress (i : Interpretation) (outputs : List ObservedOutput)
    (address : Checkpoint.Addr) : Nat :=
  ((outputs.filter fun x => i.ledgerBytes x.address == some address).map (·.lovelace)).sum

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
