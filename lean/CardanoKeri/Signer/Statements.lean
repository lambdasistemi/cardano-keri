import CardanoKeri.ApplicationCustodyHistory
import CardanoKeri.CheckpointValue

/-! # What a signer checks before signing: the two statements

A wallet about to sign a transaction that a ckeri command built for one step checks two
statements about the whole transaction. Neither one is part of any step's own acceptance: the
step's validators accept what they accept, and these statements are checks on the signer's side.

* **Nothing but the step's payments** (`NothingButPayments`, `CheckpointNothingButPayments`,
  `NothingButPaymentsOf`): every output is placed by the step, or it is change returning to the
  payer, and the treasury donation is exactly the dues of the step (`DonationIs`).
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

/-- A payment that repays the spent input `ref`: the output carries no token
and exactly the repayment datum naming `ref` (`Interpretation.repays`). A bare output, or one
carrying another input's repayment datum, repays nothing: the step's own check counts a payment
only when it names the input it repays (`paidToNaming`, `paidToAddressNaming`), and the signer
reads a payment the same way. Change and every other output keep the bare-output rule of their
step (`placedPayout`, `placedCommitment`). -/
def paymentNaming (i : Interpretation) (ref : OutRef) (x : ObservedOutput) : Bool :=
  x.assets == [] && i.repays x == some ref

/-! ## The treasury donation

A transaction's treasury donation is value that leaves the payer's hands. **The statements fix
it to exactly what the step owes, as they fix every output that leaves the payer**: a donation of
one lovelace more or less, or any donation by a step that owes none, is refused. The chain's own
check is a bound (`requiredTreasury ≤ donation`, `Application.moneyRouted`); the signer states the
exact value. The fee is not fixed here: the wallet shows it, and the chain's minimum is not the
step's to fix. -/

/-- The transaction's treasury donation is exactly `dues`. -/
def DonationIs (dues : Nat) (o : Observation) : Prop := o.donation = dues

def donationIsB (dues : Nat) (o : Observation) : Bool := o.donation == dues

/-- The Bool mirror of `DonationIs` agrees with it. -/
theorem donationIsB_iff (dues : Nat) (o : Observation) :
    donationIsB dues o = true ↔ DonationIs dues o := by
  unfold donationIsB DonationIs
  exact beq_iff_eq

instance (dues : Nat) (o : Observation) : Decidable (DonationIs dues o) := by
  unfold DonationIs
  infer_instance

/-- What a checkpoint with nothing recorded spend's flow donates to the treasury. The ordinary `Flow` carries
no donation: the model's donation field belongs to the suspended machine's `SFlow`
(`Suspension.SFlow.donation`), and an ordinary spend is the `SFlow` of that flow with the field at
its default. -/
def flowDonation (flow : Flow) : Nat := ({ base := flow } : Suspension.SFlow).donation

/-! ## Amounts

The model fixes the lovelace of almost every output a step places: a booked request holds exactly
`requestLovelace`, a delivered holding exactly the deposit, a termination request exactly
`terminationLovelace`, a checkpoint successor exactly what its state holds
(`State.heldValue`), a refund exactly what the return owes. **A placed output holds exactly that
amount, not at least it**: a surplus left in a placed output is value that left the payer's hands
and that the step did not place.

Three amounts the model leaves free, and the signer states:

* the registry's state output at its creation, its locator and the configuration record
  (`GenesisAmounts`): what the deployer's step builds;
* the registry's state output after a fold: the validator only asks that it does not shrink
  (`SingularApplicationHeld.Core:367`); the signer asks that it keeps exactly what the spent
  state output held. -/

/-- The lovelace the creation of a registry leaves in the registry's state output, its locator
and its configuration record. The model fixes none of them; the signer states them. -/
structure GenesisAmounts where
  state : Nat
  locator : Nat
  record : Nat
  deriving Repr, DecidableEq

/-- The lovelace of the registry's state output the transaction spends. -/
def spentState (release : PublishedRelease) (registry : TokenId) (o : Observation) : Option Nat :=
  (o.inputs.find? fun x => x.credential == release.statePolicy && quantity x registry == 1).map
    (·.lovelace)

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

/-- What an action places in the output `x` at `index`: the exact lovelace the step puts there,
when `x` has the shape the step places (address, token and datum), and nothing otherwise. A return
places payments only (`isRefund`). -/
def placement (i : Interpretation) (release : PublishedRelease) (genesis : GenesisAmounts)
    (o : Observation) (index : Nat) (x : ObservedOutput) : Application.Action → Option Nat
  | .createConfiguration seed at_ =>
    let registry := openedRegistry i release seed
    if index == at_ && configurationShape i release registry x then some genesis.record
    else if registryState release registry x then some genesis.state
    else if registryLocator i release registry seed x then some genesis.locator
    else none
  | .bookRegistration at_ =>
    if index == at_ then
      match decoded i.decode x with
      | some (.registration data) =>
        if registrationShape .none i.hash i.code release x data then
          (configurationOf i release data.registry o).map fun c => requestLovelace c.parameters data
        else none
      | _ => none
    else none
  | .foldRegistration input holding =>
    match namedInput o input with
    | some request => match decoded i.decode request with
      | some (.registration data) =>
        if index == holding && delivered i data x o &&
            exactAssets x [(activeAsset i.hash i.code data.registry data.key, 1)] then some data.deposit
        else if registryState release data.registry x then spentState release data.registry o
        else none
      | _ => none
    | none => none
  | .returnRegistration _ => none
  | .foldTermination _ registry _ =>
    if registryState release registry x then spentState release registry o else none
  | .bookTermination _ at_ registry key =>
    if index == at_ && terminationShape .none i.hash i.code release x registry key then
      (configurationOf i release registry o).map fun c =>
        terminationLovelace (i.economicsOf release).registry c.parameters
    else none

/-- The output at `index` is placed by the action, holding exactly what the action places. -/
def places (i : Interpretation) (release : PublishedRelease) (genesis : GenesisAmounts)
    (o : Observation) (index : Nat) (x : ObservedOutput) (a : Application.Action) : Bool :=
  placement i release genesis o index x a == some x.lovelace

/-- A payment of a return: an output at the refund address a return owes, naming the request
that return spends (`requiredReturns`). -/
def isRefund (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (x : ObservedOutput) : Bool :=
  (requiredReturns i release o).any fun entry => i.addressOf entry.2.1 == x.address && paymentNaming i entry.1 x

/-- What the returns of the transaction owe through the request `ref`. -/
def owedNaming (returns : List (OutRef × Nat × Nat)) (ref : OutRef) : Nat :=
  ((returns.filter fun entry => entry.1 == ref).map (·.2.2)).sum

/-- What the outputs pay the refund address `address`, stake part included, in payments that repay
the input `ref`. -/
def paidNaming (i : Interpretation) (outputs : List ObservedOutput) (address : Nat)
    (ref : OutRef) : Nat :=
  ((outputs.filter fun x => x.address == i.addressOf address && paymentNaming i ref x).map (·.lovelace)).sum

/-- The refund address `address` is the payer's: the payer's own whole address, or the payer's
payment credential with no stake part. The payer's payment credential with another stake part is not:
what is paid there delegates and earns for whoever holds that stake part. -/
def owedToPayer (i : Interpretation) (payer : Address) (address : Nat) : Bool :=
  i.addressOf address == payer || i.addressOf address == ⟨payer.paymentCredential, none⟩

/-- **Nothing but the step's payments**, over the application's observation. Every output is
placed by an action with exactly the amount it places, returns to the payer, or is a refund; and
the payments of a return to an address that is not the payer's (`owedToPayer`) are exactly what that
return owes it, request by request; and the treasury donation is exactly the dues of the actions
(`requiredTreasury`: the registration costs of the folded requests and the termination
donations). -/
def NothingButPayments (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) : Prop :=
  (∀ index x, o.outputs[index]? = some x →
    returnsTo payer x = true ∨ o.actions.any (places i release genesis o index x) = true ∨
      isRefund i release o x = true) ∧
  (∀ entry ∈ requiredReturns i release o, owedToPayer i payer entry.2.1 = false →
    paidNaming i o.outputs entry.2.1 entry.1 = owedNaming (requiredReturns i release o) entry.1) ∧
  DonationIs (requiredTreasury i release o) o

/-- A list of outputs all pass a test that reads their position: the same as the test passing at
each position. -/
theorem zipIdx_all_iff {α : Type} (l : List α) (p : α → Nat → Bool) :
    (l.zipIdx.all fun (x, k) => p x k) = true ↔ ∀ k x, l[k]? = some x → p x k = true := by
  simp only [List.all_eq_true]
  constructor
  · intro h k x hx
    exact h (x, k) (List.mem_zipIdx_iff_getElem?.mpr (by simpa using hx))
  · rintro h ⟨x, k⟩ hm
    have := List.mem_zipIdx_iff_getElem?.mp hm
    exact h k x (by simpa using this)

def nothingButPaymentsB (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) : Bool :=
  (o.outputs.zipIdx.all fun (x, index) =>
    returnsTo payer x || o.actions.any (places i release genesis o index x) ||
      isRefund i release o x) &&
  ((requiredReturns i release o).all fun entry =>
    owedToPayer i payer entry.2.1 ||
      paidNaming i o.outputs entry.2.1 entry.1 == owedNaming (requiredReturns i release o) entry.1) &&
  donationIsB (requiredTreasury i release o) o

/-- The Bool mirror of `NothingButPayments` agrees with it. -/
theorem nothingButPaymentsB_iff (i : Interpretation) (release : PublishedRelease)
    (genesis : GenesisAmounts) (payer : Address) (o : Observation) :
    nothingButPaymentsB i release genesis payer o = true ↔
      NothingButPayments i release genesis payer o := by
  unfold nothingButPaymentsB NothingButPayments
  rw [Bool.and_eq_true, Bool.and_eq_true, and_assoc]
  refine and_congr ?_ (and_congr ?_ (donationIsB_iff _ o))
  · rw [zipIdx_all_iff o.outputs (fun x index => returnsTo payer x ||
      o.actions.any (places i release genesis o index x) || isRefund i release o x)]
    simp only [Bool.or_eq_true]
    constructor
    · intro h index x hx
      rcases h index x hx with (a | b) | c
      · exact Or.inl a
      · exact Or.inr (Or.inl b)
      · exact Or.inr (Or.inr c)
    · intro h index x hx
      rcases h index x hx with a | b | c
      · exact Or.inl (Or.inl a)
      · exact Or.inl (Or.inr b)
      · exact Or.inr c
  · simp only [List.all_eq_true, Bool.or_eq_true, beq_iff_eq]
    constructor
    · intro h entry hm ne
      rcases h entry hm with e | e
      · exact absurd e (by simp [ne])
      · exact e
    · intro h entry hm
      cases e : owedToPayer i payer entry.2.1
      · exact Or.inr (h entry hm e)
      · exact Or.inl rfl

/-! ## Nothing but the step's payments: the checkpoint's steps

The checkpoint model states the money of a step as its `Flow` (refund, hunter, convictor) and
its successor state. The custody history (`CarrierHistory.spend`) gives the step a transaction
with the successor output; the statement over that transaction is: every output returns to the
payer, is the successor holding exactly what its state holds, or is one of the flow's payments;
and the treasury donation is the flow's (`flowDonation`: none, for an ordinary flow). -/

/-- The successor of a checkpoint spend: at the spent output's own address, holding the
checkpoint's one token, with the successor state's datum, and exactly the lovelace the state
holds (`State.heldValue` at the release's terms). -/
def successor (i : Interpretation) (release : PublishedRelease) (token : TokenId) (aid : AID)
    (old : ObservedOutput) (state : Checkpoint.State) (x : ObservedOutput) : Bool :=
  x.address == old.address && exactAssets x [(token, 1)] &&
    checkpointDatum i x == some ⟨aid, state.datumFacts⟩ &&
    x.lovelace == state.heldValue (i.economicsOf release).checkpoint (i.economicsOf release).registry

/-- The payments a flow owes, as address and amount. -/
def flowPayments (flow : Flow) : List (Nat × Nat) :=
  ([flow.refund, flow.hunter, flow.convictor].filterMap id).map fun q =>
    (q.addr, q.dreg + q.b + q.pool)

/-- A payment that repays the checkpoint `ref`, read as address and amount, in the address form a
checkpoint flow names: the ledger bytes of the output's whole address, stake part included. An
output that does not repay `ref` (no datum, another input's datum or a token), or whose address has
no ledger bytes, reads as nothing. -/
def paymentOf (i : Interpretation) (ref : OutRef) (x : ObservedOutput) : Option (Nat × Nat) :=
  if paymentNaming i ref x then (i.ledgerBytes x.address).map fun address => (address, x.lovelace) else none

/-- What a spend's outputs hold beyond the payer, the successor and `payments`, read as payments
that repay the spent checkpoint `ref`. Each payment accounts for one output. -/
def unaccountedBy (i : Interpretation) (ref : OutRef) (payer : Address)
    (isSuccessor : ObservedOutput → Bool) (payments : List (Nat × Nat)) (o : Observation) :
    List (Option (Nat × Nat)) :=
  payments.foldl (fun rest q => rest.erase (some q))
    ((o.outputs.filter fun x => !returnsTo payer x && !isSuccessor x).map (paymentOf i ref))

/-- What a checkpoint spend's outputs hold beyond the payer, the successor and the payments of
its flow. Each payment of the flow accounts for one output. -/
def unaccounted (i : Interpretation) (release : PublishedRelease) (token : TokenId) (aid : AID)
    (payer : Address) (old : ObservedOutput) (flow : Flow) (state : Checkpoint.State)
    (o : Observation) : List (Option (Nat × Nat)) :=
  unaccountedBy i old.reference payer (successor i release token aid old state)
    (flowPayments flow) o

/-- **Nothing but the step's payments**, over a checkpoint spend's transaction. -/
def CheckpointNothingButPayments (i : Interpretation) (release : PublishedRelease)
    (token : TokenId) (aid : AID) (payer : Address) (old : ObservedOutput) (flow : Flow)
    (state : Checkpoint.State) (o : Observation) : Prop :=
  (o.outputs.filter (successor i release token aid old state)).length ≤ 1 ∧
  unaccounted i release token aid payer old flow state o = [] ∧
  DonationIs (flowDonation flow) o

def checkpointNothingButPaymentsB (i : Interpretation) (release : PublishedRelease)
    (token : TokenId) (aid : AID) (payer : Address) (old : ObservedOutput) (flow : Flow)
    (state : Checkpoint.State) (o : Observation) : Bool :=
  decide ((o.outputs.filter (successor i release token aid old state)).length ≤ 1) &&
  (unaccounted i release token aid payer old flow state o).isEmpty &&
  donationIsB (flowDonation flow) o

/-- The Bool mirror of `CheckpointNothingButPayments` agrees with it. -/
theorem checkpointNothingButPaymentsB_iff (i : Interpretation) (release : PublishedRelease)
    (token : TokenId) (aid : AID) (payer : Address) (old : ObservedOutput) (flow : Flow)
    (state : Checkpoint.State) (o : Observation) :
    checkpointNothingButPaymentsB i release token aid payer old flow state o = true ↔
      CheckpointNothingButPayments i release token aid payer old flow state o := by
  unfold checkpointNothingButPaymentsB CheckpointNothingButPayments
  simp only [Bool.and_eq_true, decide_eq_true_eq, List.isEmpty_iff, donationIsB, DonationIs,
    beq_iff_eq, and_assoc]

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
  unfold onlyDeploymentScriptsB OnlyDeploymentScripts
  simp only [Bool.and_eq_true, List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true',
    List.contains_iff_mem]
  constructor
  · rintro ⟨⟨hm, hi⟩, hx⟩
    refine ⟨fun entry h => hm entry h, fun run h => hi run h, fun x h s => ?_⟩
    rcases hx x h with h1 | h1
    · simp [s] at h1
    · exact h1
  · rintro ⟨hm, hi, hx⟩
    refine ⟨⟨hm, hi⟩, fun x h => ?_⟩
    by_cases s : script x.credential = true
    · exact Or.inr (hx x h s)
    · exact Or.inl (by simpa using s)

end CardanoKeri.Signer
