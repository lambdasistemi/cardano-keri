import CardanoKeri.AttestationFixtures
import CardanoKeri.DuplicityExamples
import CardanoKeri.Registry
import SingularRetired.Lemmas.FoldWitnessTransaction

/-! Transaction fixtures for executable registry journeys.
These assemble model transactions; the imported judgments decide acceptance.
Every successful journey step carries its actual reachability derivation.
No fixture represents a wallet transaction or production implementation. -/
namespace CardanoKeri.Registry.Scenarios

def p : Params := {
  D := 10, Mc := 4, Mr := 2,
  hD := by decide }
def cfg : Singular.Config := {
  root := Singular.rootOf [], minimumTip := 1,
  processTime := 5, retractTime := 0, applicationPolicy := 7, activePolicy := 8,
  registryId := 9, registrationCost := 2, bookingWidth := 1 }
/-- A finite observer read for the economic examples. Each convicted carrier
has its own producing transaction and the specified native position. -/
def convictionFixture (aid epoch sn : Nat) : Conviction :=
  ⟨⟨105 + (aid - 11), 0⟩, CheckpointConviction.Fixtures.comparison aid epoch sn⟩

def env : Env := {
  bookingPolicy := Attestation.Fixtures.bookingPolicy
  bookingTx := Attestation.Fixtures.readBooking [⟨100,0,711,14⟩, ⟨101,0,712,14⟩,
    ⟨102,0,713,14⟩, ⟨103,0,714,14⟩, ⟨104,0,715,14⟩, ⟨300,0,711,14⟩]
  presentedConviction := fun aid => some (convictionFixture aid 1 1),
  convictionReads := ⟨CardanoKeri.Attestation.Fixtures.policies, fun ref =>
    if ref.tx ≥ 105 && ref.index == 0 then some (CardanoKeri.Attestation.Fixtures.convictionSpend ⟨ref.tx - 2, 0⟩) else none⟩ }

structure Reached where
  state : Sys
  proof : Reach p env cfg state

def start : Reached := ⟨Sys.init cfg, .init⟩

def execute (before : Reached) (action : Action) : Except String (Flow × Reached) :=
  match h : stepFn p env action before.state with
  | .error reason => .error reason
  | .ok (flow, after) => .ok (flow, ⟨after, .next before.proof h⟩)

def registrationAt (s : Sys) (aid reference pool0 destination : Nat) : Singular.RegistrationBooking :=
  let tag : Singular.Approval := {
    policy := s.config.applicationPolicy, edge := .insertActive, key := aid,
    owner := 42, destination := destination,
    assetName := Singular.applicationTagAssetName aid 42 destination 0 }
  let bare : Singular.RegistrationRequest := {
    reference := ⟨reference, 0⟩, registryId := s.config.registryId, key := aid,
    refundAddress := 42, destination := destination, submittedAt := 1,
    registrationCost := s.config.registrationCost, declaredTip := s.config.minimumTip,
    carrierAda := p.Mc + p.D + pool0, datum := some (aid + 700),
    contents := {
      lovelace := p.Mc + p.D + pool0 + s.config.minimumTip + s.config.registrationCost,
      applicationTags := [tag], trieReadyTags := [] } }
  let request := { bare with contents.trieReadyTags := [bare.trieReadyTag s.config] }
  { request, interval := ⟨0, 1⟩,
    trieReadyTagsMinted := request.contents.trieReadyTags,
    applicationTagsMinted := [tag] }

def registration (s : Sys) (aid reference : Nat) (pool0 : Nat := 0) : Singular.RegistrationBooking :=
  registrationAt s aid reference pool0 (aid + 100)

def termination (s : Sys) (aid reference : Nat) : Except String CardanoKeri.Registry.TerminationBooking := do
  let some carrier := carrierAt s aid | throw "fixture-carrier-missing"
  let spend := carrier.convictedSpend.getD ⟨⟨105, 0⟩, aid, ⟨1, 1⟩⟩
  let bare : Singular.TerminationRequest := {
    reference := ⟨reference, 0⟩, registryId := s.config.registryId, key := aid,
    destination := carrier.original.output, declaredTip := s.config.minimumTip,
    carrierAda := p.Mr, singularTags := [s.config.singularTag aid],
    contents := { lovelace := p.Mr + s.config.minimumTip, trieReadyTags := [], applicationTags := [] } }
  let request := { bare with contents.trieReadyTags := [bare.trieReadyTag s.config] }
  pure {
    convictedReference := spend.reference, position := spend.position, request, custodyInputs := [carrier.original],
    trieReadyTagsMinted := request.contents.trieReadyTags }

/-- Build a finite mixed batch with explicit ordinary funding and fee.
The structural result supplies the proposed root; actual economic execution
still checks observation, routing, tags, timing, authorization and balances. -/
def foldTransaction (s : Sys) (references : List Singular.OutRef)
    (time funding fee : Nat) : Except String (Singular.EconomicUtxo × Singular.EconomicTransaction) := do
  let world := s.toWorld
  let fresh := Singular.terminationWitnessFresh world
  let members ← references.mapM fun ref => match Singular.foldMemberAt world ref with
    | some member => Except.ok member
    | none => Except.error "fixture-request-missing"
  let result ← Singular.foldBatch (Singular.foldProjectedRegistry world)
    (members.map (Singular.foldLegacyRequest s.config))
  let carrierOutputs := members.filterMap fun member => match member with
    | .termination _ => none
    | .registration b => some {
        Singular.foldWitnessOrdinary b.request.carrierAda with
        output := { (Singular.foldWitnessOrdinary b.request.carrierAda).output with
          address := some b.request.destination, datum := Singular.datumFormOf b.request.datum,
          datumValue := b.request.datum }
        singularTags := [s.config.singularTag b.request.key] }
  let obligations := Singular.foldObligations members
  let outputs := [Singular.foldWitnessState result.state.config] ++ carrierOutputs ++
    [Singular.foldWitnessOrdinary (funding + obligations.tips - fee)]
  let ready := members.flatMap fun member => match member with
    | .registration b => b.request.contents.trieReadyTags
    | .termination b => b.request.contents.trieReadyTags
  let application := members.flatMap fun member => match member with
    | .registration b => b.request.contents.applicationTags
    | .termination _ => []
  let transaction : Singular.EconomicTransaction := {
    identity := fresh + 1, outputs,
    transaction := {
      inputs := (references ++ [Singular.OutRef.mk fresh 0, Singular.OutRef.mk fresh 1]).map Singular.foldWitnessInput,
      outputs := outputs.map (·.output), mint := [], signers := [], refunds := [],
      validity := some ⟨time, time + 1⟩, fee, donation := obligations.donation }
    trieReadyMint := ready.map (fun tag => (tag, -1)),
    applicationMint := application.map (fun tag => (Singular.applicationTagIdentity tag, -1)),
    singularMint := Singular.foldMint s.config members }
  pure (Singular.terminationWitnessUnspent world funding, transaction)

/-- Return booked registrations: each refund address is paid its request's
contents less its declared tip, the spender takes the tips as the fee, and the
transaction reads the current registry state. No signer is present. -/
def returnTransaction (s : Sys) (references : List Singular.OutRef) (time : Nat)
    (ground : Singular.RejectReason := .expired) :
    Except String (Singular.EconomicUtxo × Singular.Rejection) := do
  let world := s.toWorld
  let fresh := Singular.terminationWitnessFresh world
  let bookings ← references.mapM fun ref =>
    match s.registrations.find? (fun b => b.request.reference == ref) with
    | some b => Except.ok b
    | none => Except.error "fixture-registration-missing"
  let outputs := bookings.map fun b => { Singular.foldWitnessOrdinary
    (b.request.contents.lovelace - b.request.declaredTip) with
    output.address := some b.request.refundAddress }
  let transaction : Singular.EconomicTransaction := {
    identity := fresh + 1, outputs
    transaction := {
      inputs := references.map Singular.foldWitnessInput
      referenceInputs := [Singular.foldWitnessInput ⟨fresh, 0⟩]
      outputs := outputs.map (·.output), mint := [], signers := [], refunds := [],
      validity := some ⟨time, time + 1⟩,
      fee := (bookings.map (·.request.declaredTip)).sum }
    trieReadyMint := (bookings.flatMap (·.request.contents.trieReadyTags)).map (fun tag => (tag, -1))
    applicationMint := (bookings.flatMap (·.request.contents.applicationTags)).map
      (fun tag => (Singular.applicationTagIdentity tag, -1)) }
  pure (Singular.terminationWitnessUnspent world 0,
    { transaction, stateReference := ⟨fresh, 0⟩,
      members := references.map (fun ref => (ref, ground)) })

end CardanoKeri.Registry.Scenarios
