import CardanoKeri.ApplicationCustodyHistory
import CardanoKeri.CheckpointValue

/-! The two statements a signer needs, as decidable predicates over the model's own
transaction observation (`Application.Observation`). Nothing here is part of any step's
acceptance: the predicates are only stated, to show that the accepted model does not make them.

* `NothingButPayments`: every output is one the step places (by its address, its token and its
  datum) or returns to the payer of the step's inputs.
* `OnlyDeploymentScripts`: every script that runs (minting policy, invoked script, spent
  script output) is one of the deployment's.

What the model's observation does not carry is not stated: there is no field for a
reference script carried by an output, and a withdrawal shows only as an invoked script. -/

namespace CardanoKeri.Necessity

open Singular SingularApplicationHeld CardanoKeri.Application CardanoKeri.Checkpoint

/-! ## Common shapes -/

/-- An output that returns to the payer: the payer's full address. -/
def returnsTo (payer : Address) (x : ObservedOutput) : Bool := x.address == payer

/-- A bare payment output: no token and no datum. -/
def plain (x : ObservedOutput) : Bool :=
  x.assets == [] && x.datum == .empty && x.stakingCredential == none

/-! ## What the registry places

The registry script's own outputs: the successor of its state output and, at creation, the
locator. These are the registry's, not the application's, and the registry places them. -/

def registryState (release : PublishedRelease) (registry : TokenId) (x : ObservedOutput) : Bool :=
  x.credential == release.statePolicy && x.stakingCredential == none &&
    exactAssets x [(registry, 1)] && (match x.datum with | .root _ => true | _ => false)

def registryLocator (i : Interpretation) (release : PublishedRelease) (registry : TokenId)
    (seed : OutRef) (x : ObservedOutput) : Bool :=
  x.credential == release.statePolicy && x.stakingCredential == none &&
    exactAssets x [(locatorAsset i.hash i.code registry, 1)] &&
    x.datum == .locator seed release.applicationPolicy

/-! ## The application's steps -/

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
placed by an action, returns to the payer, or is a refund; and the refunds to an address
other than the payer's are exactly what the returns owe it. -/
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

theorem nothingButPaymentsB_iff (i : Interpretation) (release : PublishedRelease)
    (payer : Address) (o : Observation) :
    nothingButPaymentsB i release payer o = true ↔ NothingButPayments i release payer o := by
  unfold nothingButPaymentsB NothingButPayments
  rw [Bool.and_eq_true, List.all_eq_true, List.all_eq_true]
  apply and_congr
  · constructor
    · intro h index x at_
      have := h (x, index) (List.mem_zipIdx_iff_getElem?.mpr at_)
      simpa [Bool.or_eq_true, or_assoc] using this
    · intro h entry member
      have := h entry.2 entry.1 (List.mem_zipIdx_iff_getElem?.mp member)
      simpa [Bool.or_eq_true, or_assoc] using this
  · constructor
    · intro h entry member other
      have := h entry member
      simpa [other] using this
    · intro h entry member
      by_cases same : entry.1 = payer.paymentCredential
      · simp [same]
      · simp [h entry member same]

instance (i : Interpretation) (release : PublishedRelease) (payer : Address) (o : Observation) :
    Decidable (NothingButPayments i release payer o) :=
  decidable_of_iff _ (nothingButPaymentsB_iff i release payer o)

/-! ## The checkpoint's steps

The checkpoint model states the money of a step as its `Flow` (refund, hunter, convictor) and
its successor state. The custody history (`Application.Custody.CarrierHistory.spend`) gives the
step a transaction with the successor output; the statement over that transaction is: every
output returns to the payer, is the successor, or is one of the flow's payments. -/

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
    ((o.outputs.filter fun x => !returnsTo payer x && !successor i token aid old state x).map (paymentOf i))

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

theorem checkpointNothingButPaymentsB_iff (i : Interpretation) (token : TokenId) (aid : AID)
    (payer : Address) (old : ObservedOutput) (flow : Flow) (state : Checkpoint.State) (o : Observation) :
    checkpointNothingButPaymentsB i token aid payer old flow state o = true ↔
      CheckpointNothingButPayments i token aid payer old flow state o := by
  simp [checkpointNothingButPaymentsB, CheckpointNothingButPayments, List.isEmpty_iff]

instance (i : Interpretation) (token : TokenId) (aid : AID) (payer : Address)
    (old : ObservedOutput) (flow : Flow) (state : Checkpoint.State) (o : Observation) :
    Decidable (CheckpointNothingButPayments i token aid payer old flow state o) :=
  decidable_of_iff _ (checkpointNothingButPaymentsB_iff i token aid payer old flow state o)

/-! ## Only the deployment's scripts

Only scripts that run are judged: minting policies, invoked scripts and spent script outputs.
The observation's credential is a number that does not say whether it is a key or a script, so
that fact is an input (`script`). The observation carries no reference script, and a withdrawal
is visible only as an invoked script: nothing is stated about those. -/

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

theorem onlyDeploymentScriptsB_iff (d : Scripts) (script : Nat → Bool) (o : Observation) :
    onlyDeploymentScriptsB d script o = true ↔ OnlyDeploymentScripts d script o := by
  unfold onlyDeploymentScriptsB OnlyDeploymentScripts
  rw [Bool.and_eq_true, Bool.and_eq_true, List.all_eq_true, List.all_eq_true, List.all_eq_true,
    and_assoc]
  refine and_congr (by simp) (and_congr (by simp) ⟨fun h x member isScript => ?_, fun h x member => ?_⟩)
  · simpa [isScript] using h x member
  · cases isScript : script x.credential
    · simp
    · simpa using h x member isScript

instance (d : Scripts) (script : Nat → Bool) (o : Observation) :
    Decidable (OnlyDeploymentScripts d script o) :=
  decidable_of_iff _ (onlyDeploymentScriptsB_iff d script o)

end CardanoKeri.Necessity
