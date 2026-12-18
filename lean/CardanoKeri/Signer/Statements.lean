import CardanoKeri.ApplicationCustodyHistory
import CardanoKeri.CheckpointValue

/-! # What a signer checks before signing: the two statements

A wallet about to sign a transaction that a ckeri command built for one step checks two
statements about the whole transaction. Neither one is part of any step's own acceptance: the
step's validators accept what they accept, and these statements are checks on the signer's side.

* **Nothing but the step's payments** (`NothingButPayments`, `CheckpointNothingButPayments`):
  every output is placed by the step, or it is change returning to the payer.
* **Only the deployment's scripts** (`OnlyDeploymentScripts`): every minting policy, every
  invoked script and every spent script output belongs to the ckeri deployment.

Each statement is a `Prop` with a `Bool` mirror and a theorem stating that the two agree. The
mirror is what a rule engine executes.

What the model's observation does not carry is not stated: it has no field for a reference
script carried by an output, no signatories, and a withdrawal shows only as an invoked script.
The statements are silent on those; `Signer/Shapes.lean` lists them per step. -/

set_option autoImplicit false

namespace CardanoKeri.Signer

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint

/-! ## Common shapes -/

/-- An output that returns to the payer: the payer's full address. -/
def returnsTo (payer : Address) (x : ObservedOutput) : Bool := x.address == payer

/-- A bare payment output: no token, no datum and no stake credential. -/
def plain (x : ObservedOutput) : Bool :=
  x.assets == [] && x.datum == .empty && x.stakingCredential == none

/-! ## What the registry places

The registry script's own outputs: the successor of its state output and, at creation, the
locator. They are the registry's, not the application's, and the registry places them. -/

def registryState (release : PublishedRelease) (registry : TokenId) (x : ObservedOutput) : Bool :=
  x.credential == release.statePolicy && x.stakingCredential == none &&
    exactAssets x [(registry, 1)] && (match x.datum with | .root _ => true | _ => false)

def registryLocator (i : Interpretation) (release : PublishedRelease) (registry : TokenId)
    (seed : OutRef) (x : ObservedOutput) : Bool :=
  x.credential == release.statePolicy && x.stakingCredential == none &&
    exactAssets x [(locatorAsset i.hash i.code registry, 1)] &&
    x.datum == .locator seed release.applicationPolicy

/-! ## Nothing but the step's payments: the application's steps -/

/-- The output at `index` is one the action places, by address, token and datum. A return
places payments only (`isRefund`). -/
def places (i : Interpretation) (release : PublishedRelease) (o : Observation) (index : Nat)
    (x : ObservedOutput) : Application.Action → Bool
  | .createConfiguration seed at_ =>
    let registry := openedRegistry i release seed
    (index == at_ && configurationShape i release registry x) ||
      registryState release registry x || registryLocator i release registry seed x
  | .bookRegistration at_ =>
    index == at_ && (match decoded i.decode x with
      | some (.registration data) => registrationShape .none i.hash i.code release x data
      | _ => false)
  | .foldRegistration input holding =>
    (match namedInput o input with
    | some request => match decoded i.decode request with
      | some (.registration data) =>
        (index == holding && delivered i data x o) || registryState release data.registry x
      | _ => false
    | none => false)
  | .returnRegistration _ => false
  | .foldTermination _ registry _ => registryState release registry x
  | .bookTermination _ at_ registry key =>
    index == at_ && terminationShape .none i.hash i.code release x registry key

/-- A payment to a refund address a return owes (`requiredRefunds`). -/
def isRefund (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (x : ObservedOutput) : Bool :=
  plain x && (requiredRefunds i release o).any (·.1 == x.credential)

/-- What the returns of the transaction owe one address. -/
def owed (refunds : List (Nat × Nat)) (address : Nat) : Nat :=
  ((refunds.filter fun other => other.1 == address).map (·.2)).sum

/-- **Nothing but the step's payments**, over the application's observation. Every output is
placed by an action, returns to the payer, or is a refund; and the refunds to an address other
than the payer's are exactly what the returns owe it. -/
def NothingButPayments (i : Interpretation) (release : PublishedRelease) (payer : Address)
    (o : Observation) : Prop :=
  (∀ index x, o.outputs[index]? = some x →
    returnsTo payer x = true ∨ o.actions.any (places i release o index x) = true ∨
      isRefund i release o x = true) ∧
  (∀ entry ∈ requiredRefunds i release o, entry.1 ≠ payer.paymentCredential →
    paidTo (o.outputs.filter (isRefund i release o)) entry.1 =
      owed (requiredRefunds i release o) entry.1)

def nothingButPaymentsB (i : Interpretation) (release : PublishedRelease) (payer : Address)
    (o : Observation) : Bool :=
  (o.outputs.zipIdx.all fun (x, index) =>
    returnsTo payer x || o.actions.any (places i release o index x) || isRefund i release o x) &&
  ((requiredRefunds i release o).all fun entry =>
    entry.1 == payer.paymentCredential ||
      paidTo (o.outputs.filter (isRefund i release o)) entry.1 ==
        owed (requiredRefunds i release o) entry.1)

/-- The Bool mirror of `NothingButPayments` agrees with it. -/
theorem nothingButPaymentsB_iff (i : Interpretation) (release : PublishedRelease)
    (payer : Address) (o : Observation) :
    nothingButPaymentsB i release payer o = true ↔ NothingButPayments i release payer o := by
  sorry

/-! ## Nothing but the step's payments: the checkpoint's steps

The checkpoint model states the money of a step as its `Flow` (refund, hunter, convictor) and
its successor state. The custody history (`CarrierHistory.spend`) gives the step a transaction
with the successor output; the statement over that transaction is: every output returns to the
payer, is the successor, or is one of the flow's payments. -/

/-- The successor of a checkpoint spend: at the spent output's own address, holding the
checkpoint's one token, with the successor state's datum. -/
def successor (i : Interpretation) (token : TokenId) (aid : AID) (old : ObservedOutput)
    (state : Checkpoint.State) (x : ObservedOutput) : Bool :=
  x.address == old.address && exactAssets x [(token, 1)] &&
    checkpointDatum i x == some ⟨aid, state.datumFacts⟩

/-- The payments a flow owes, as address and amount. -/
def flowPayments (flow : Flow) : List (Nat × Nat) :=
  ([flow.refund, flow.hunter, flow.convictor].filterMap id).map fun q =>
    (q.addr, q.dreg + q.b + q.pool)

/-- A bare payment read as address and amount, in the address form a checkpoint flow names: the
interpretation's `refundTo` of the output's credential. An output that is not a bare payment, or
whose address has no such form, reads as nothing. -/
def paymentOf (i : Interpretation) (x : ObservedOutput) : Option (Nat × Nat) :=
  if plain x then (i.refundTo x.credential).map fun address => (address, x.lovelace) else none

/-- What a checkpoint spend's outputs hold beyond the payer, the successor and the payments of
its flow. Each payment of the flow accounts for one output. -/
def unaccounted (i : Interpretation) (token : TokenId) (aid : AID) (payer : Address)
    (old : ObservedOutput) (flow : Flow) (state : Checkpoint.State) (o : Observation) :
    List (Option (Nat × Nat)) :=
  (flowPayments flow).foldl (fun rest q => rest.erase (some q))
    ((o.outputs.filter fun x => !returnsTo payer x && !successor i token aid old state x).map
      (paymentOf i))

/-- **Nothing but the step's payments**, over a checkpoint spend's transaction. -/
def CheckpointNothingButPayments (i : Interpretation) (token : TokenId) (aid : AID)
    (payer : Address) (old : ObservedOutput) (flow : Flow) (state : Checkpoint.State)
    (o : Observation) : Prop :=
  (o.outputs.filter (successor i token aid old state)).length ≤ 1 ∧
  unaccounted i token aid payer old flow state o = []

def checkpointNothingButPaymentsB (i : Interpretation) (token : TokenId) (aid : AID)
    (payer : Address) (old : ObservedOutput) (flow : Flow) (state : Checkpoint.State)
    (o : Observation) : Bool :=
  decide ((o.outputs.filter (successor i token aid old state)).length ≤ 1) &&
  (unaccounted i token aid payer old flow state o).isEmpty

/-- The Bool mirror of `CheckpointNothingButPayments` agrees with it. -/
theorem checkpointNothingButPaymentsB_iff (i : Interpretation) (token : TokenId) (aid : AID)
    (payer : Address) (old : ObservedOutput) (flow : Flow) (state : Checkpoint.State)
    (o : Observation) :
    checkpointNothingButPaymentsB i token aid payer old flow state o = true ↔
      CheckpointNothingButPayments i token aid payer old flow state o := by
  sorry

/-! ## Only the deployment's scripts

Only scripts that run are judged: minting policies, invoked scripts and spent script outputs.
The observation's credential is a number that does not say whether it is a key or a script, so
that fact is an input (`script`); the wallet reads it from the address of each input. -/

/-- The deployment's minting and withdrawal scripts, and the credentials of the outputs its
scripts guard. -/
structure Scripts where
  policies : List Nat
  addresses : List Nat

/-- **Only the deployment's scripts**: every minted policy and every invoked script is the
deployment's, and every spent script output sits at one of the deployment's scripts. -/
def OnlyDeploymentScripts (d : Scripts) (script : Nat → Bool) (o : Observation) : Prop :=
  (∀ entry ∈ o.assets.mint, entry.1.policy ∈ d.policies) ∧
  (∀ run ∈ o.assets.invoked, run ∈ d.policies) ∧
  (∀ x ∈ o.inputs, script x.credential = true → x.credential ∈ d.addresses)

def onlyDeploymentScriptsB (d : Scripts) (script : Nat → Bool) (o : Observation) : Bool :=
  (o.assets.mint.all fun entry => d.policies.contains entry.1.policy) &&
  (o.assets.invoked.all fun run => d.policies.contains run) &&
  (o.inputs.all fun x => !script x.credential || d.addresses.contains x.credential)

/-- The Bool mirror of `OnlyDeploymentScripts` agrees with it. -/
theorem onlyDeploymentScriptsB_iff (d : Scripts) (script : Nat → Bool) (o : Observation) :
    onlyDeploymentScriptsB d script o = true ↔ OnlyDeploymentScripts d script o := by
  sorry

end CardanoKeri.Signer
