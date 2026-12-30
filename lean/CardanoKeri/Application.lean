import SingularApplicationHeld.Client
import CardanoKeri.Attestation
import CardanoKeri.Registry
import CardanoKeri.ConsumerIdentity

/-! KERI's application on Singular's public application-held model.

The public registry `singular_state(A)` checks, at a fold, that each request
carries the registration approval its holding commits to and that the holding
holds at least the committed deposit. Everything else is the application's:
the configuration record, booking, how a request is spent, and the money a
fold or a return moves. This module states KERI's application `A_keri` against
`models/singular-application-held` at the public pin.

* The configuration record of a registry is minted once, in the registry's
  genesis transaction, at the application address, with `retractTime = 0`.
  A registry whose state policy is not `state(A_keri)` gets none. Besides the
  request parameters it records the credential of the checkpoint validator,
  where the registry's checkpoints live.
* Booking reads the configuration record by reference and mints one
  registration approval. Everything KERI validates about a registration it
  validates here, before the approval exists: the key has its inception
  evidence, and the initial datum the request carries and the approval commits
  is exactly the initial state the checkpoint model's registration step writes
  for the request's key. A fold or a return shows no evidence and validates no
  datum. The request's `initialDatum` is the datum itself, as in the upstream
  model: its client copies the field into the holding. That an approval's name
  commits the datum by its hash is the byte encoding of the approval preimage
  (`Interpretation.code`), not a second reading of the field.
  The approval commits the checkpoint validator's
  credential as the holding address, which is not the application's, and the
  deposit, which is the whole carrier the holding will hold; the request holds
  exactly the deposit, the registration cost and the registry's minimum tip.
* Until its deadline a request is spent only by a fold that delivers what the
  approval commits: a holding at the committed address, carrying the committed
  datum, with exactly the deposit and the one new active token. The folder
  takes all of it from the request's data on chain: the address, the datum and
  the deposit. It is the fold the upstream client builds
  (`SingularApplicationHeld.buildFold`, `public_fold_accepted`). From the deadline anyone may
  return it, paying its refund address everything but the tip, in outputs whose inline repayment
  datum names the request (`paidToNaming`): an output that names another input does not count.
* A fold's treasury donation is at least the registration costs of the
  requests it folds.
* A conviction leaves the checkpoint's convicted output at the checkpoint
  validator's address: a convicted datum, exactly the registry's
  minimum ADA and the registry's active token. A termination booking, open to
  anyone, spends that output and mints exactly one termination approval of the
  registry and of the key of the datum's AID; it places the termination
  request at the application address with an empty datum, exactly the active
  token and the approval, holding the economic termination carrier `Mr` plus
  the registry's minimum tip. The booker keeps the rest of the minimum ADA.
  The checkpoint validator releases a convicted output only into such a booking
  (`convictedOutputReleased`).
* A termination request has no deadline and is spent only by a fold that
  reads the configuration record by reference and burns its approval and its
  active token; the fold's treasury donation also covers the request's
  lovelace less the minimum tip.
* The whole mint under the application policy is what the actions justify:
  one configuration token per created record, one registration approval per
  distinct booked output, one termination approval per termination booking,
  one approval burned per fold or return, one termination approval burned per
  terminating fold. Each booked output is booked once. `A_keri` mints
  nothing else. A key's termination is booked at most once per transaction:
  each booking requires exactly one approval of its key minted, and a
  terminating fold of the key requires one burned.

The application address holds configuration records and requests only. A
delivered checkpoint lives at the checkpoint validator's address, whose own
spends (advance, conviction, freeze, top-up) the checkpoint and economic models
state, and whose convicted output only a termination booking releases; the
application never spends a checkpoint.

The network is not a field of any approval preimage: a Plutus address carries
no network identifier. It is fixed by the chain the transaction runs on, where
the ledger refuses outputs naming another network and the registry seed exists
on one chain only. This is a declared technical boundary of the model. -/
namespace CardanoKeri.Application
open Singular SingularApplicationHeld

/-- The address of a validator credential, with no stake credential: the address the
checkpoint validator's holdings sit at. -/
def checkpointAddress (credential : Nat) : Address := ⟨credential, none⟩

/-- KERI's configuration record of a registry: the upstream request
parameters and the credential of the checkpoint validator, where a fold
delivers the registry's checkpoints. -/
structure Configuration where
  parameters : ApplicationParameters
  checkpointCredential : Nat
  deriving Repr, DecidableEq

/-- What a checkpoint validator is parametrized by (`checkpoint_register.ak:96-127`): the identity of the
registry whose policy and name its identifier tokens carry (`state_policy`, `registry_name`), the registry's
terms (the deposit `d_reg`, the freeze bond, the minimum ADA) and the parameters of the suspended machine
(`window`, `stake`, `treasury_amount`). They are fixed by the script the spent output sits at, never by the
transaction that spends it. -/
structure ScriptDeployment where
  registry : TokenId
  rp : CardanoKeri.Registry.Params
  p : CardanoKeri.Checkpoint.Suspension.SParams

/-- The interpretation KERI's application runs under: the upstream preimage
codec and hash, the AID key encoding, the request datum decoder, the
configuration record's datum decoder, the checkpoint datum decoder (the AID
and the state facts a version 2 checkpoint datum carries), and the refund
address a checkpoint datum records for a request's refund address (its ledger
bytes on the chain the transaction runs on; `none` when no payable refund can
carry it). All are inputs here;
their concrete choices live with the vectors. At genesis the deployer supplies
the seed and published configuration. At booking whoever books supplies the
request, initial datum and inception evidence. The mint derives names, decodes
the configuration and checkpoint, and converts the refund address. The Singular
folder burns approvals and delivers public holdings. A returner spends an
expired request and pays its recorded refund. A termination booker spends the
convicted checkpoint and the application mint reads its identifier. -/
structure Interpretation where
  hash : Hash
  code : Codec
  keyOf : CardanoKeri.Checkpoint.AID → Key
  decode : DecodeApplication
  decodeConfiguration : Nat → Option Configuration
  decodeCheckpoint : Nat → Option CardanoKeri.ConsumerIdentity.DecodedDatum
  /-- The state of the suspended machine a checkpoint datum records, with the identifier it
  names: an ordinary, claimed or suspended checkpoint (`CardanoKeri.CheckpointSuspensionDatum`).
  A claimed or suspended checkpoint carries a version constructor the ordinary reader refuses, so
  this is the reader that sees every spend of the suspended machine. It returns the datum facts of
  the state (`CheckpointSuspensionDatum.datumFacts`): the pool is held in the value, not recorded. -/
  decodeRecorded : Nat →
    Option (CardanoKeri.Checkpoint.AID × CardanoKeri.Checkpoint.Suspension.SState)
  /-- The whole address a request's refund address names: its payment credential and its stake part.
  The request datum holds a whole Plutus address (`Registration.refund_address`), and the validators
  compare a whole address with it. The reading is a function, so one refund address names one
  payment credential with one stake part. A Plutus address carries no network. -/
  addressOf : Nat → Address
  /-- A refund address with no stake part is written as its payment credential is. -/
  addressOf_plain : ∀ raw, (addressOf raw).stakingCredential = none →
    (addressOf raw).paymentCredential = raw
  /-- The payment credential a refund address names, written alone, is the address with that credential
  and no stake part: no number is both a payment credential and an address with a stake part. -/
  addressOf_credential : ∀ raw,
    addressOf (addressOf raw).paymentCredential = ⟨(addressOf raw).paymentCredential, none⟩
  /-- The form a checkpoint datum records an address in: its ledger bytes on the network the
  checkpoint validator is applied to (`refund.ledger_bytes`); `none` for an address no payable
  refund can equal (a pointer stake part). -/
  ledgerBytes : Address → Option CardanoKeri.Checkpoint.Addr
  /-- Two addresses with the same ledger bytes are one address, stake part included. -/
  ledgerBytes_injective : ∀ a b bytes, ledgerBytes a = some bytes → ledgerBytes b = some bytes → a = b
  /-- The deployment of the checkpoint validator whose script credential this is: the parameters the
  validator was applied to. A credential is the hash of the script with its parameters, so it names them;
  a transaction that spends a checkpoint at this credential is read under them and chooses none of them.
  `none` for a credential that is no checkpoint validator. -/
  deployedAt : Nat → Option ScriptDeployment
  /-- At registration and termination booking, the application mint checks the terms
  used in the transaction against the economics of the release it runs. -/
  economicsOf : CardanoKeri.ReleaseEconomicsOf
  /-- A raw application datum is one constructor of one sum type (`HeldDatum`): it never
  decodes both as a registration request or a live holding and as a configuration record. This
  is the model's statement of what the datum type guarantees on chain
  (`onchain/lib/cardano_keri/application/held.ak`), where Singular's reference application
  recognises a record by the same datum. The record is therefore never an input that a
  request decoder also accepts. -/
  decodersDisjoint : ∀ raw, decode raw ≠ none → decodeConfiguration raw = none
  /-- The output reference a repayment datum names: the datum a refund output carries inline,
  naming the output the refund repays (the checkpoint a conviction spends, the request a return
  spends). A payment counts for a check only when it is made by an output whose datum names the
  input that check repays (`paidToNaming`), so one output cannot satisfy the checks of two inputs. -/
  decodeRepayment : Nat → Option OutRef
  /-- A repayment datum is a constructor of its own: it is never also a registration request, a
  configuration record, a checkpoint with nothing recorded datum or a recorded checkpoint of the suspended
  machine. This is the model's statement of what the datum types guarantee on chain, as
  `decodersDisjoint` is for the application's own datums. -/
  repaymentDisjoint : ∀ raw, decodeRepayment raw ≠ none →
    decode raw = none ∧ decodeConfiguration raw = none ∧ decodeCheckpoint raw = none ∧
      decodeRecorded raw = none
  /-- A registration request is never also a checkpoint datum: the two are datums of different
  validators' types. A request returned and a checkpoint convicted in one transaction are
  therefore two different outputs, and so two different references. -/
  requestNotCheckpoint : ∀ raw, decode raw ≠ none → decodeCheckpoint raw = none
  /-- A registration request is never also a recorded checkpoint datum, as it is never an
  ordinary one (`requestNotCheckpoint`). A request returned and a checkpoint settled or convicted
  in one transaction are therefore two different outputs. -/
  requestNotRecorded : ∀ raw, decode raw ≠ none → decodeRecorded raw = none

/-- The booking application is configured with the inception policy and the
claim digest. Signature and receipt verification belong to that policy in the
booking transaction. -/
structure Env where
  bookingPolicy : Attestation.Policy

def Env.bookingAsset (env : Env) (release : PublishedRelease) (index : Nat)
    (data : RegistrationData) : TokenId :=
  env.bookingPolicy.asset (.book release.applicationPolicy index data.initialDatum data.deposit)

/-- One KERI registry deployment: the published release of `A_keri` and the
seed its registry state was created from. -/
structure Deployment where
  release : PublishedRelease
  seed : OutRef
  deriving Repr, DecidableEq

/-- The deployment a consumer's relying context names. -/
def Deployment.ofContext (c : CardanoKeri.ConsumerIdentity.Context) : Deployment :=
  ⟨c.release, c.seed⟩

/-- The registry a creation opens: the state token named from the spent seed and
the application's own policy (`State { seed, application }`), under the one state
script of the release. The creation action does not supply it. -/
def openedRegistry (i : Interpretation) (release : PublishedRelease) (seed : OutRef) : TokenId :=
  stateAsset i.hash i.code release seed release.applicationPolicy

/-- The registry this deployment names: the one its seed opens with its release's application. -/
def Deployment.registry (i : Interpretation) (d : Deployment) : TokenId :=
  openedRegistry i d.release d.seed

/-- The token of a registry's configuration record, under the application policy. -/
def configurationAsset (i : Interpretation) (release : PublishedRelease) (registry : TokenId) :
    TokenId :=
  ⟨release.applicationPolicy, i.hash (i.code (.applicationConfiguration registry))⟩

/-- The registration approval KERI mints for an AID of a deployment. The
network is not an argument: see the module note. -/
def approval (i : Interpretation) (d : Deployment) (aid : CardanoKeri.Checkpoint.AID)
    (address : Address) (datum deposit : Nat) : TokenId :=
  registrationApproval i.hash i.code d.release (d.registry i) (i.keyOf aid) address datum deposit

/-- The application's operations, each naming the output it creates or the
input it spends. -/
inductive Action where
  | createConfiguration (seed : OutRef) (index : Nat)
  | bookRegistration (index : Nat)
  | foldRegistration (input : OutRef) (holding : Nat)
  | returnRegistration (input : OutRef)
  | foldTermination (input : OutRef) (registry : TokenId) (key : Key)
  | bookTermination (convicted : OutRef) (index : Nat) (registry : TokenId) (key : Key)
  deriving Repr, DecidableEq

def Action.input? : Action → Option OutRef
  | .foldRegistration ref _ | .returnRegistration ref | .foldTermination ref _ _ => some ref
  | _ => none

/-- What the application validator observes of one transaction. -/
structure Observation where
  assets : SingularApplicationHeld.Assets.TxView
  inputs : List ObservedOutput
  outputs : List ObservedOutput
  referenceInputs : List OutRef
  referenceOutputs : List ObservedOutput
  interval : Interval
  donation : Nat
  /-- How many redeemers the whole transaction carries, the fold's own included: `tx.redeemers` of
  the script context, exactly one for each purpose a Plutus script validates (the ledger refuses a
  missing one and an extra one). A fact of the transaction that the observation reports; the model
  does not derive it from the inputs and the mint. -/
  redeemers : Nat
  actions : List Action

/-! ## The configuration record -/

/-- The configuration a datum decodes to under a given configuration decoder. -/
def configurationDatumBy (decodeConfiguration : Nat → Option Configuration)
    (output : ObservedOutput) : Option Configuration :=
  match output.datum with | .application raw => decodeConfiguration raw | _ => none

/-- The configuration an output's datum decodes to. -/
def configurationDatum (i : Interpretation) (output : ObservedOutput) : Option Configuration :=
  configurationDatumBy i.decodeConfiguration output

/-- A configuration record of `registry`: at the application address with no stake
credential, with a configuration datum and exactly its own token. -/
def configurationShape (i : Interpretation) (release : PublishedRelease) (registry : TokenId)
    (output : ObservedOutput) : Bool :=
  output.credential == release.applicationCredential &&
  output.stakingCredential == none &&
  (configurationDatum i output).isSome &&
  exactAssets output [(configurationAsset i release registry, 1)]

/-- The configuration of `registry`, read by reference from its record. -/
def configurationOf (i : Interpretation) (release : PublishedRelease) (registry : TokenId)
    (o : Observation) : Option Configuration :=
  match o.referenceOutputs.find? (fun c =>
      configurationShape i release registry c && o.referenceInputs.contains c.reference) with
  | some c => configurationDatum i c
  | none => none

/-- A datum a request decoder reads is not a configuration record. -/
theorem configurationDatum_none_of_decoded (i : Interpretation) {output : ObservedOutput}
    {d : ApplicationDatum} (h : decoded i.decode output = some d) :
    configurationDatum i output = none := by
  cases hdat : output.datum <;> simp only [decoded, configurationDatum, configurationDatumBy, hdat] at h ⊢
  case application raw => exact i.decodersDisjoint raw (by simp [h])
  all_goals first | rfl | simp at h

/-- A KERI registry has no retraction window. -/
def parametersValid (p : ApplicationParameters) : Bool := p.retractTime == 0

/-- The creations of the registry `seed` opens that a transaction carries. -/
def creationsOf (seed : OutRef) (o : Observation) : Nat :=
  (o.actions.filter fun a => match a with
    | .createConfiguration s _ => decide (s = seed)
    | _ => false).length

/-- The configuration record is created in the genesis transaction of the registry
the seed opens (`openedRegistry`): the seed is spent once, the state script runs
and mints the registry's state token once, the configuration token is minted
once, the transaction carries one creation for that registry, and the record holds
valid parameters, sits at the application address with no stake credential and
holds only that token. The registry is derived from the seed and the release's
application, never supplied. -/
def createConfiguration (i : Interpretation) (release : PublishedRelease)
    (seed : OutRef) (output : ObservedOutput) (o : Observation) : Bool :=
  let registry := openedRegistry i release seed
  configurationShape i release registry output &&
  (match configurationDatum i output with | some c => parametersValid c.parameters | none => false) &&
  o.assets.spent.count seed == 1 &&
  o.assets.invoked.contains release.statePolicy &&
  SingularApplicationHeld.Assets.mintQty o.assets registry == 1 &&
  SingularApplicationHeld.Assets.mintQty o.assets (configurationAsset i release registry) == 1 &&
  creationsOf seed o == 1

/-! ## The initial checkpoint state -/

/-- The address a checkpoint datum records for a request's refund address: the ledger bytes of the
whole address it names. -/
def Interpretation.refundTo (i : Interpretation) (refundAddress : Nat) :
    Option CardanoKeri.Checkpoint.Addr :=
  i.ledgerBytes (i.addressOf refundAddress)

/-- The pool a request's deposit leaves above the registry's minimum ADA, the
checkpoint deposit and the freeze bond; `none` when the deposit does not
cover them. -/
def initialPool (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (data : RegistrationData) : Option CardanoKeri.Checkpoint.Value :=
  if rp.Mc + cp.D + cp.B ≤ data.deposit then some (data.deposit - (rp.Mc + cp.D + cp.B)) else none

/-- The state the checkpoint model's registration step writes for a request
(`Checkpoint.Step.register`, `initialState_is_registration`): live at
sequence number and epoch 0, neither poisoned, frozen nor topped up, born at
the request's booking bound, refunding to `refund`, holding the deposit's
pool, which covers at least one premium. `none` when the pool does not. -/
def initialState (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (refund : CardanoKeri.Checkpoint.Addr) (data : RegistrationData) :
    Option CardanoKeri.Checkpoint.State :=
  match initialPool rp cp data with
  | some pool =>
    if cp.P ≤ pool then some (.checkpointLive ⟨0, 0, false, false, data.bookedAt, refund, pool, false⟩)
    else none
  | none => none

/-- A raw datum is exactly the initial state of the request's key: it decodes
as a checkpoint datum of the AID whose key the request names, carrying the
facts of the initial state for the refund address the request names. The pool
is not a datum fact; it is the holding's lovelace above the floor. -/
def initialStateDatum (i : Interpretation) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (data : RegistrationData) (raw : Nat) : Bool :=
  match i.refundTo data.refundAddress with
  | some refund =>
    match i.decodeCheckpoint raw, initialState rp cp refund data with
    | some d, some s => i.keyOf d.aid == data.key && d.state == s.datumFacts
    | _, _ => false
  | none => false

/-- A holding's datum is exactly the initial state of the request's key. -/
def writesInitialState (i : Interpretation) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (data : RegistrationData) (holding : ObservedOutput) : Bool :=
  match holding.datum with
  | .application raw => initialStateDatum i rp cp data raw
  | _ => false

/-! ## Booking -/

/-- The exact lovelace a booked request holds: the committed deposit, the
registration cost and the registry's minimum tip. -/
def requestLovelace (p : ApplicationParameters) (data : RegistrationData) : Nat :=
  data.deposit + p.registrationCost + p.minimumTip

/-- The booking clock: the request records its booking transaction's
validity upper bound, the interval is no wider than the booking width, and
the deadline is that bound plus the processing time. -/
def bookingClock (p : ApplicationParameters) (data : RegistrationData) (interval : Interval) : Bool :=
  nonemptyInterval interval && data.bookedAt == interval.upper &&
  interval.upper - interval.lower ≤ p.bookingWidth &&
  data.processDeadline == data.bookedAt + p.processTime &&
  data.reclaimEnd == data.processDeadline + p.retractTime

/-- A KERI booking. The request names a registry whose state policy is
`state(A_keri)` and whose configuration record is read by reference; it
commits as the holding address the checkpoint validator's credential that the
record names, which is not the application credential, and a deposit of at
least the registry's minimum ADA plus its deposit; it holds exactly
`requestLovelace`; its key has its inception evidence; it publishes the
its initial datum is exactly the initial state of its key;
exactly one approval of its payload is minted. -/
def bookRegistration (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation)
    (output : ObservedOutput) : Bool :=
  match decoded i.decode output with
  | some (.registration data) =>
    match configurationOf i release data.registry o with
    | some c =>
      registrationShape .none i.hash i.code release output data &&
      data.registry.policy == release.statePolicy &&
      data.holdingAddress == checkpointAddress c.checkpointCredential &&
      c.checkpointCredential != release.applicationCredential &&
      rp.Mc + rp.D ≤ data.deposit &&
      output.lovelace == requestLovelace c.parameters data &&
      bookingClock c.parameters data o.interval &&
      SingularApplicationHeld.Assets.mintQty o.assets (env.bookingAsset release output.reference.index data) == 1 &&
      initialStateDatum i rp cp data data.initialDatum &&
      SingularApplicationHeld.Assets.mintQty o.assets (registrationAsset i.hash i.code release data) == 1
    | none => false
  | _ => false

/-! ## Spending a request -/

/-- The holding a fold delivers is what the approval commits: at the committed
address, carrying the committed datum, holding exactly the committed deposit
and the one newly minted active token of the key. Nothing here is KERI's: the
address, the datum and the deposit are the request's data, and the holding the
upstream client builds from them satisfies it (`public_holding_delivered`). -/
def delivered (i : Interpretation) (data : RegistrationData)
    (holding : ObservedOutput) (o : Observation) : Bool :=
  let active := activeAsset i.hash i.code data.registry data.key
  holding.address == data.holdingAddress &&
  decide (holding.datum = .application data.initialDatum) &&
  holding.lovelace == data.deposit &&
  quantity holding active == 1 &&
  SingularApplicationHeld.Assets.mintQty o.assets active == 1

/-- A genuine checkpoint of a registration, in the terms the checkpoint
validator and a consumer recognise it by: at the checkpoint validator's
credential the configuration record names, which is not the application
credential; holding the one active token of the request's key under the
registry the request names, whose state policy is `state(A_keri)`; carrying
the committed initial datum; holding exactly the committed deposit. -/
def genuine (i : Interpretation) (release : PublishedRelease) (c : Configuration)
    (data : RegistrationData) (holding : ObservedOutput) : Prop :=
  holding.credential = c.checkpointCredential ∧
  holding.credential ≠ release.applicationCredential ∧
  data.registry.policy = release.statePolicy ∧
  quantity holding (activeAsset i.hash i.code data.registry data.key) = 1 ∧
  holding.datum = .application data.initialDatum ∧
  holding.lovelace = data.deposit

/-- The approval the request carries is burned. -/
def approvalBurned (i : Interpretation) (release : PublishedRelease) (data : RegistrationData)
    (o : Observation) : Bool :=
  SingularApplicationHeld.Assets.mintQty o.assets (registrationAsset i.hash i.code release data) == -1

/-- A fold's whole validity interval ends by the request's deadline. -/
def foldWindow (data : RegistrationData) (interval : Interval) : Bool :=
  nonemptyInterval interval && interval.upper ≤ data.processDeadline

/-- A return's whole validity interval starts at the request's deadline or later. -/
def returnWindow (data : RegistrationData) (interval : Interval) : Bool :=
  nonemptyInterval interval && data.processDeadline ≤ interval.lower

/-- The spend of a booked registration request. The configuration record is
read by reference. A fold must end by the deadline and deliver what the
approval commits. A return must start at the deadline or later. Neither reads
the inception evidence nor validates the datum: the booking did both. With
`retractTime = 0` the two windows are the upstream processing and cleanup
phases (`windows_are_upstream_phases`). -/
def spendRegistration (i : Interpretation) (release : PublishedRelease)
    (o : Observation) (action : Action) (input : ObservedOutput) (data : RegistrationData) : Bool :=
  match configurationOf i release data.registry o with
  | none => false
  | some c =>
    parametersValid c.parameters &&
    registrationShape .none i.hash i.code release input data &&
    approvalBurned i release data o &&
    match action with
    | .foldRegistration _ index =>
      foldWindow data o.interval &&
      (match o.outputs[index]? with
        | some holding => delivered i data holding o
        | none => false)
    | .returnRegistration _ => returnWindow data o.interval
    | _ => false

/-- The spend of a termination request: only a fold that reads the
configuration record by reference and burns its approval and its active token
with the state policy running. -/
def spendTermination (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (input : ObservedOutput) (registry : TokenId) (key : Key) : Bool :=
  (configurationOf i release registry o).isSome &&
  terminationShape .none i.hash i.code release input registry key &&
  SingularApplicationHeld.Assets.mintQty o.assets (terminationApproval i.hash i.code release registry key) == -1 &&
  SingularApplicationHeld.Assets.mintQty o.assets (activeAsset i.hash i.code registry key) == -1 &&
  o.assets.invoked.contains registry.policy

/-! ## Booking a termination -/

/-- A checkpoint state that is convicted. -/
def checkpointConvictedState : CardanoKeri.Checkpoint.State → Bool
  | .checkpointConvicted _ => true
  | _ => false

/-- The checkpoint datum of an output: its AID and the state facts it carries. -/
def checkpointDatum (i : Interpretation) (output : ObservedOutput) :
    Option CardanoKeri.ConsumerIdentity.DecodedDatum :=
  match output.datum with | .application raw => i.decodeCheckpoint raw | _ => none

/-- The convicted input admitted at booking. Read the native position from the
named input after checking its credential, minimum ADA, active asset, key and
convicted datum. The application needs no conviction evidence at this mint. -/
def readConvictedSpend (i : Interpretation) (rp : Registry.Params) (c : Configuration)
    (registry : TokenId) (key : Key) (input : ObservedOutput) : Option ConvictedSpend :=
  match checkpointDatum i input with
  | some ⟨aid, .checkpointConvicted position⟩ =>
    if input.credential == c.checkpointCredential && input.lovelace == rp.Mc &&
        exactAssets input [(activeAsset i.hash i.code registry key, 1)] && i.keyOf aid == key then
      some ⟨input.reference, aid, position⟩
    else none
  | _ => none

def convictedOutput (i : Interpretation) (rp : Registry.Params) (c : Configuration)
    (registry : TokenId) (key : Key) (input : ObservedOutput) : Bool :=
  (readConvictedSpend i rp c registry key input).isSome

/-- The exact lovelace a termination request holds: the economic termination
carrier `Mr` and the registry's minimum tip (`Registry.bookTermination`). -/
def terminationLovelace (rp : CardanoKeri.Registry.Params) (p : ApplicationParameters) : Nat :=
  rp.Mr + p.minimumTip

/-- A termination booking, open to anyone. The configuration record of a
registry whose state policy is `state(A_keri)` is read by reference; the spent
input is the convicted checkpoint's convicted output for the key; the placed
output is the termination request (`terminationShape`: the application
address, an empty datum, exactly the active token and the termination
approval) holding exactly `terminationLovelace`; exactly one termination
approval of the registry and key is minted. -/
def bookTermination (i : Interpretation) (rp : CardanoKeri.Registry.Params)
    (release : PublishedRelease) (o : Observation) (input output : ObservedOutput)
    (registry : TokenId) (key : Key) : Bool :=
  match configurationOf i release registry o with
  | some c =>
    registry.policy == release.statePolicy &&
    convictedOutput i rp c registry key input &&
    terminationShape .none i.hash i.code release output registry key &&
    output.lovelace == terminationLovelace rp c.parameters &&
    SingularApplicationHeld.Assets.mintQty o.assets (terminationApproval i.hash i.code release registry key) == 1
  | none => false

/-- The checkpoint validator's one spend of a convicted output: the transaction
mints exactly one termination approval of the registry and of the key of the
convicted datum's AID. The application policy checks the rest of the booking. -/
def convictedOutputReleased (i : Interpretation) (release : PublishedRelease) (registry : TokenId)
    (input : ObservedOutput) (o : Observation) : Bool :=
  match checkpointDatum i input with
  | some d => checkpointConvictedState d.state &&
    SingularApplicationHeld.Assets.mintQty o.assets
      (terminationApproval i.hash i.code release registry (i.keyOf d.aid)) == 1
  | none => false

/-- The input an action names, spent exactly once in this transaction. -/
def namedInput (o : Observation) (ref : OutRef) : Option ObservedOutput :=
  if o.assets.spent.count ref == 1 && (o.inputs.filter fun x => decide (x.reference = ref)).length == 1
  then o.inputs.find? (fun x => decide (x.reference = ref)) else none

/-- One action. -/
def action (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) : Action → Bool
  | .createConfiguration seed index => match o.outputs[index]? with
    | some output => createConfiguration i release seed output o
    | none => false
  | .bookRegistration index => match o.outputs[index]? with
    | some output => decide (i.economicsOf release = ⟨rp, cp⟩) &&
      output.reference.index == index && bookRegistration i env rp cp release o output
    | none => false
  | .foldTermination ref registry key => match namedInput o ref with
    | some input => spendTermination i release o input registry key
    | none => false
  | .bookTermination ref index registry key => match namedInput o ref, o.outputs[index]? with
    | some input, some output => decide (i.economicsOf release = ⟨rp, cp⟩) &&
      bookTermination i rp release o input output registry key
    | _, _ => false
  | a@(.foldRegistration ref _) | a@(.returnRegistration ref) => match namedInput o ref with
    | some input => match decoded i.decode input with
      | some (.registration data) => spendRegistration i release o a input data
      | _ => false
    | none => false

/-! ## The money a transaction moves -/

/-- The parameters a spent registration request is paid under, with its data. -/
def spentRequest (i : Interpretation) (release : PublishedRelease) (o : Observation) (ref : OutRef) :
    Option (ObservedOutput × RegistrationData × ApplicationParameters) := do
  let input ← namedInput o ref
  let .registration data ← decoded i.decode input | none
  let c ← configurationOf i release data.registry o
  return (input, data, c.parameters)

/-- Every return, with the request it spends, the refund address that request names and
everything it owes that address: the request's lovelace less the tip. -/
def requiredReturns (i : Interpretation) (release : PublishedRelease) (o : Observation) :
    List (OutRef × Nat × Nat) :=
  o.actions.filterMap fun a => match a with
    | .returnRegistration ref => (spentRequest i release o ref).map fun (input, data, p) =>
        (ref, data.refundAddress, input.lovelace - p.minimumTip)
    | _ => none

/-- Every return pays its refund address everything but the tip. -/
def requiredRefunds (i : Interpretation) (release : PublishedRelease) (o : Observation) :
    List (Nat × Nat) :=
  (requiredReturns i release o).map (·.2)

/-- What a terminating fold owes the treasury: the request's lovelace less the
registry's minimum tip (the economic termination donation). -/
def terminationDonation (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (ref : OutRef) (registry : TokenId) : Option Nat := do
  let input ← namedInput o ref
  let c ← configurationOf i release registry o
  return input.lovelace - c.parameters.minimumTip

/-- What one action owes the treasury: a fold its request's registration cost,
a terminating fold its termination donation. -/
def Action.treasuryDue (i : Interpretation) (release : PublishedRelease) (o : Observation) :
    Action → Option Nat
  | .foldRegistration ref _ => (spentRequest i release o ref).map fun (_, _, p) => p.registrationCost
  | .foldTermination ref registry _ => terminationDonation i release o ref registry
  | _ => none

/-- The registration costs of the requests this transaction folds, and the
termination donations of the termination requests it folds. -/
def requiredTreasury (i : Interpretation) (release : PublishedRelease) (o : Observation) : Nat :=
  (o.actions.filterMap (Action.treasuryDue i release o)).sum

/-- The lovelace the transaction's outputs pay to the refund address `address`: the whole address it
names, its stake part included. -/
def paidTo (i : Interpretation) (outputs : List ObservedOutput) (address : Nat) : Nat :=
  ((outputs.filter fun x => x.address == i.addressOf address).map (·.lovelace)).sum

/-- The output reference an output's repayment datum names; `none` for an output whose datum is
not a repayment datum. -/
def Interpretation.repays (i : Interpretation) (output : ObservedOutput) : Option OutRef :=
  match output.datum with | .application raw => i.decodeRepayment raw | _ => none

/-- The lovelace the transaction's outputs pay to the refund address `address` in outputs whose
repayment datum names `ref`: the payments one input's check may count. An output is at the refund
address only when its whole address is the one named, stake part included: the validator compares
`output.address == address` (`paid_to_naming`, `application/spend.ak`). -/
def paidToNaming (i : Interpretation) (outputs : List ObservedOutput) (address : Nat)
    (ref : OutRef) : Nat :=
  ((outputs.filter fun x => x.address == i.addressOf address && i.repays x == some ref).map (·.lovelace)).sum

/-- Refunds are paid in full: the returns of one request are paid, to the refund address that
request names, at least what they owe together, and only outputs whose repayment datum names that
request count. The treasury donation covers the registration costs and the termination
donations. -/
def moneyRouted (i : Interpretation) (release : PublishedRelease) (o : Observation) : Bool :=
  let returns := requiredReturns i release o
  returns.all (fun entry =>
    ((returns.filter fun other => other.1 == entry.1).map (·.2.2)).sum ≤
      paidToNaming i o.outputs entry.2.1 entry.1) &&
  requiredTreasury i release o ≤ o.donation

/-! ## The application's mint -/

/-- The tokens under the application policy one action justifies, with their
quantities: its configuration token, the approval of the request it books, the
termination approval it books, the approval of the request it folds or
returns, or the termination approval it burns. -/
def Action.justifies (i : Interpretation) (release : PublishedRelease) (o : Observation) :
    Action → List (TokenId × Int)
  | .createConfiguration seed _ => [(configurationAsset i release (openedRegistry i release seed), 1)]
  | .bookRegistration index => match o.outputs[index]? with
    | some output => match decoded i.decode output with
      | some (.registration data) => [(registrationAsset i.hash i.code release data, 1)]
      | _ => []
    | none => []
  | .foldRegistration ref _ | .returnRegistration ref => match namedInput o ref with
    | some input => match decoded i.decode input with
      | some (.registration data) => [(registrationAsset i.hash i.code release data, -1)]
      | _ => []
    | none => []
  | .foldTermination _ registry key => [(terminationApproval i.hash i.code release registry key, -1)]
  | .bookTermination _ _ registry key => [(terminationApproval i.hash i.code release registry key, 1)]

/-- The output a booking books, a registration's or a termination's. -/
def Action.booking? : Action → Option Nat
  | .bookRegistration index | .bookTermination _ index _ _ => some index
  | _ => none

/-- The outputs the transaction books, in action order. -/
def bookedOutputs (o : Observation) : List Nat := o.actions.filterMap Action.booking?

/-- Each booked output is booked once. -/
def bookedOnce (o : Observation) : Bool := decide (bookedOutputs o).Nodup

/-- The mint the actions justify. With each booked output booked once
(`bookedOnce`), the approvals it mints are one per distinct booked output. -/
def justifiedMint (i : Interpretation) (release : PublishedRelease) (o : Observation) :
    List (TokenId × Int) :=
  o.actions.flatMap (Action.justifies i release o)

/-- The quantity of `asset` the actions justify. -/
def justifiedQty (i : Interpretation) (release : PublishedRelease) (o : Observation)
    (asset : TokenId) : Int :=
  (((justifiedMint i release o).filter fun entry => entry.1 == asset).map (·.2)).sum

/-- The mint under the application policy is exactly the justified mint: every
token minted or justified under it has the justified quantity. -/
def mintClosed (i : Interpretation) (release : PublishedRelease) (o : Observation) : Bool :=
  ((o.assets.mint.map (·.1) ++ (justifiedMint i release o).map (·.1)).filter fun asset =>
      asset.policy == release.applicationPolicy).all fun asset =>
    SingularApplicationHeld.Assets.mintQty o.assets asset == justifiedQty i release o asset

/-- Every input at the application address is named by an action: the
application validator runs for each one it guards. No action names a
checkpoint: checkpoints live at the checkpoint validator's address. -/
def inputsCovered (release : PublishedRelease) (o : Observation) : Bool :=
  o.inputs.all fun input => input.credential != release.applicationCredential ||
    o.actions.any fun a => decide (a.input? = some input.reference)

/-- A configuration record is never spent, by any action or redeemer: no input at
the application address carries a configuration datum. This is an explicit
refusal, not a consequence of no action naming the input. -/
def recordsUnspentBy (decodeConfiguration : Nat → Option Configuration)
    (release : PublishedRelease) (o : Observation) : Bool :=
  o.inputs.all fun input =>
    !(input.credential == release.applicationCredential &&
      (configurationDatumBy decodeConfiguration input).isSome)

def recordsUnspent (i : Interpretation) (release : PublishedRelease) (o : Observation) : Bool :=
  recordsUnspentBy i.decodeConfiguration release o

/-- The application accepts a transaction. -/
def accepted (i : Interpretation) (env : Env) (rp : CardanoKeri.Registry.Params)
    (cp : CardanoKeri.Checkpoint.Params) (release : PublishedRelease) (o : Observation) : Bool :=
  recordsUnspent i release o && inputsCovered release o && o.actions.all (action i env rp cp release o) && moneyRouted i release o &&
    mintClosed i release o && bookedOnce o

/-! ## The fold the Singular client builds -/

/-- What KERI's adapter adds to the fold the upstream client builds
(`SingularApplicationHeld.buildFold`), as the application validator observes
it: the registry's configuration record read by reference, the treasury
donation, and the application's redeemers, one per change of the registry's
own redeemer and naming the same input and holding. Nothing else is added:
the inputs, the outputs, the mint and the validity interval are the client's.
The number of redeemers is that of the finished transaction, which whoever
builds the observation states. -/
def adapted (fold : FoldObservation) (record : ObservedOutput) (donation redeemers : Nat) :
    Observation :=
  { assets := fold.assets, inputs := fold.spentOutputs, outputs := fold.outputs,
    referenceInputs := [record.reference], referenceOutputs := [record],
    interval := fold.interval, donation, redeemers,
    actions := fold.changes.map fun change => match change with
      | .register reference _ holding _ => .foldRegistration reference holding
      | .terminate reference key => .foldTermination reference fold.before.identity key }

end CardanoKeri.Application
