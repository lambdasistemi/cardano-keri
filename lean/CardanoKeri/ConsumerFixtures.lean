import CardanoKeri.ConsumerIdentity
import CardanoKeri.CheckpointSystemFixtures
import CardanoKeri.RegistryScenarioFixtures

/-! Connected model fixture. Structural naturals, not Plutus bytes,
cryptography, a KERI datum codec or ledger execution. Both imported folds run.
The separate Checkpoint and Registry money abstractions remain unchanged. -/
namespace CardanoKeri.ConsumerIdentity.Witness
open CardanoKeri.Checkpoint
namespace R
export CardanoKeri.Registry (Sys bookRegistration bindingAt)
end R
namespace S
export CardanoKeri.Registry.Scenarios (p cfg env registrationAt foldTransaction)
end S

-- The registry fixture's deposit `D = 10` is this deposit plus freeze bond. -/
def cp : Params := { D := 8, B := 2, P := 1, W := 5, hD := by decide, hB := by decide }
def evidence : TraceWire.EnvTable := {
  rotationTo := (List.range 12).map fun n => (n, n, n + 1)
  depositAuthorized := List.range 13
  quorum := List.range 13
  duplicityAt := (List.range 13).map fun n => (n, n)
  writers := TraceWire.WriterTable.fixture 11 711 ((List.range 12).map fun n => (n, n, n + 1)) }
def ce : Env := evidence.toEnv 11
def registryEnvironment : CardanoKeri.Registry.TraceWire.EnvTable := {
  bookings := CardanoKeri.Attestation.Fixtures.bookingTransactions [⟨100, 0, 711, 17⟩, ⟨300, 0, 711, 14⟩, ⟨101, 0, 712, 14⟩]
  convictionTransactions := ([11, 12] : List Nat).map (fun aid =>
    ⟨⟨105 + (aid - 11), 0⟩, CardanoKeri.Attestation.Fixtures.convictionSpend ⟨103 + (aid - 11), 0⟩⟩)
  convictions := [CardanoKeri.Registry.Scenarios.convictionFixture 11 8 8, CardanoKeri.Registry.Scenarios.convictionFixture 12 1 1, CardanoKeri.Registry.Scenarios.convictionFixture 13 1 1] }
def context : Context := {
  network := 0
  release := { applicationPolicy := 7, applicationCredential := 110, stateProgram := 88, statePolicy := 8 },
  seed := ⟨91, 0⟩, aid := 11, checkpointCredential := 111 }
/-- A second release with no waiting period, applied at its own checkpoint credential. -/
def immediateContext : Context := { context with
  release := ⟨17, 120, 98, 18⟩,
  checkpointCredential := 121 }

/-- The two release fixtures differ in their waiting time. -/
def economicsOf (release : AH.PublishedRelease) : CardanoKeri.ReleaseEconomics :=
  ⟨S.p, if release = immediateContext.release then {cp with W := 0} else cp⟩

def resolveEconomics (release : AH.PublishedRelease) : Option CardanoKeri.ReleaseEconomics :=
  if release = context.release ∨ release = immediateContext.release then some (economicsOf release)
  else none

def fixtureCodec : AH.Codec
  | .state seed application => [0, seed.tx, seed.index, application]
  | .locator registry => [5, registry.policy, registry.name]
  | .active registry key => [1, registry.policy, registry.name, key]
  | .applicationConfiguration registry => [2, registry.policy, registry.name]
  | .registrationApproval registry key address datum deposit =>
    [3, registry.policy, registry.name, key, address.paymentCredential,
      (address.stakingCredential.map (· + 1)).getD 0, datum, deposit]
  | .terminationApproval registry key => [4, registry.policy, registry.name, key]
def interpretation : Interpretation := {
  hash := fun xs => xs.foldl (fun acc n => acc * 1000003 + n + 1) 0
  code := fixtureCodec
  keyOf := id
  economicsOf := economicsOf
  decode := fun release raw => if (release == context.release || release == immediateContext.release) && raw == 711 then
    some ⟨11, .checkpointLive ⟨0, 0, false, false, 1, 42, 3, false⟩⟩ else none }
def abstractRegistry (r : Singular.TokenId) : Nat :=
  if r == registryAsset interpretation context then 9 else r.name + 100
-- Finite witness interpretation only, not a cryptographic root implementation.
def commit : SingularApplicationHeld.TrieCommit := List.length

def inputFor (context : Context) : Except String RegistrationInput := do
  let config := { S.cfg with
    applicationPolicy := context.release.applicationPolicy
    activePolicy := context.release.statePolicy }
  let terms := context.economics interpretation
  let initial := CardanoKeri.Registry.Sys.init config
  let booking := S.registrationAt initial context.aid 100 3 context.checkpointCredential
  let attested := CardanoKeri.Attestation.Fixtures.bookingTx
    [.book config.applicationPolicy booking.request.reference.index 711 booking.request.carrierAda]
  let env := { registryEnvironment.toEnv with
    bookingTx := fun tx => if tx == booking.request.reference.tx then some attested
      else registryEnvironment.toEnv.bookingTx tx }
  let (_, booked) ← R.bookRegistration terms.registry env initial booking
  let (u, tx) ← S.foldTransaction booked [booking.request.reference] 2 1 1
  let registry := registryAsset interpretation context
  let active := representativeAsset interpretation context
  let approval := SingularApplicationHeld.registrationApproval interpretation.hash interpretation.code
    context.release registry 11 ⟨booking.request.destination, none⟩ 711 booking.request.carrierAda
  let some stateInput := u.find? (fun item => item.2.output.role == .state)
    | throw "fixture-no-economic-state"
  let locator := SingularApplicationHeld.locatorAsset interpretation.hash interpretation.code registry
  let configuration := SingularApplicationHeld.configurationToken interpretation.hash
    interpretation.code context.release.applicationPolicy registry
  let genesisOutput : AH.ObservedOutput := {
    reference := stateInput.1, credential := context.release.statePolicy,
    lovelace := stateInput.2.output.lovelace, datum := .root (commit []), assets := [(registry, 1)] }
  let locatorOutput : AH.ObservedOutput := {
    reference := ⟨stateInput.1.tx, 7⟩, credential := context.release.statePolicy, lovelace := 2,
    datum := .locator context.seed context.release.applicationPolicy, assets := [(locator, 1)] }
  let recordOutput : AH.ObservedOutput := {
    reference := ⟨stateInput.1.tx, 8⟩, credential := context.release.applicationCredential,
    lovelace := 2, datum := .application 712, assets := [(configuration, 1)] }
  let genesisTx : SingularApplicationHeld.Assets.TxView := {
    spent := [context.seed],
    outputs := [⟨genesisOutput.assets⟩, ⟨locatorOutput.assets⟩, ⟨recordOutput.assets⟩],
    mint := [(registry, 1), (locator, 1), (configuration, 1)],
    invoked := [context.release.statePolicy, context.release.applicationPolicy] }
  let fullInputs := (u.filter fun item => Singular.inputsContainReference tx.transaction.inputs item.1).map fun item =>
    if item.1 == stateInput.1 then genesisOutput else
    SingularApplicationHeld.ObservedOutput.mk item.1 42 item.2.output.lovelace .empty
      (if item.1 == booking.request.reference then [(approval, 1)] else []) none
  let nextTrie := Singular.trieSet [] 11 (.known .active)
  let fullOutputs := tx.outputs.zipIdx.map fun (eo, index) =>
    SingularApplicationHeld.ObservedOutput.mk ⟨tx.identity, index⟩
      (if index == 0 then context.release.statePolicy else eo.output.address.getD 42)
      eo.output.lovelace
      (if index == 0 then .root (commit nextTrie) else
        if index == 1 then .application 711 else .empty)
      (if index == 0 then [(registry, 1)] else if index == 1 then [(active, 1)] else []) none
  let some stateAfter := fullOutputs[0]? | throw "fixture-state-output-missing"
  let before : SingularApplicationHeld.PublicRegistry := {
    identity := registry, seed := context.seed, application := context.release.applicationPolicy,
    state := genesisOutput, trie := [] }
  let fullFold : SingularApplicationHeld.FoldObservation := {
    before := before, after := { before with state := stateAfter, trie := nextTrie },
    assets := {
      spent := tx.transaction.inputs.filterMap (·.ref),
      outputs := fullOutputs.map (fun o => ⟨o.assets⟩), mint := [(active, 1), (approval, -1)],
      invoked := [context.release.statePolicy, context.release.applicationPolicy] },
    spentOutputs := fullInputs, outputs := fullOutputs,
    changes := [.register booking.request.reference 11 1 booking.request.carrierAda],
    signers := [], interval := ⟨2, 3⟩, fee := tx.transaction.fee, donation := tx.transaction.donation }
  pure {
    registryParams := terms.registry, registryEnv := env, configuration := config,
    checkpointParams := terms.checkpoint, checkpointEnv := ce, now := 1, refund := 42, pool := 3,
    genesisTx := genesisTx, genesisOutputs := [genesisOutput, locatorOutput, recordOutput], booking := booking,
    unspent := u, economicTx := tx, fullFold := fullFold, holdingIndex := 1 }

def input : Except String RegistrationInput := inputFor context

def run : Except String (RegistrationInput × Registered) := do
  let q ← input
  let r ← registerJoint interpretation context abstractRegistry commit q
  pure (q, r)
end CardanoKeri.ConsumerIdentity.Witness
