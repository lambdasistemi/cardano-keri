import CardanoKeri.ApplicationVectors
import CardanoKeri.ConsumerFixtures
import SingularApplicationHeld.Reader

/-! Executed checks of the design E creation rows, on concrete fixtures.

Each check evaluates the model's own definitions on a fixture and fails the build when the
result is wrong. A creation of a registry from its seed and application is accepted; the same
seed under another application names another registry; a creation whose state token is named
from another application, whose record is staked, whose configuration token is minted twice
or created twice is refused; a transaction that spends a configuration record is refused even
when a decoder also reads the record's datum as a registration request; a fold that also spends
a locator is refused while the same fold with an extra unrelated input is accepted; the
consumer's genesis without a locator is refused. -/
namespace CardanoKeri.Application.CreationChecks
open Singular SingularApplicationHeld CardanoKeri.Application.Vectors
open CardanoKeri.ConsumerIdentity.Bytes (ofBytes)

private def terms := i.economicsOf release
private def accepts (j : Interpretation) (o : Observation) : Bool :=
  accepted j env terms.registry terms.checkpoint release o

/-- The same release with another application policy. -/
private def foreignApplication : PublishedRelease :=
  { release with applicationPolicy := ofBytes (scriptHash 9) }

/-! ### The state name opens the application -/

#guard registryFor release != registryFor foreignApplication
#guard Deployment.registry i ⟨release, seed⟩ != Deployment.registry i ⟨foreignApplication, seed⟩
#guard Deployment.registry i ⟨release, seed⟩ == registry

open CardanoKeri.ConsumerIdentity CardanoKeri.ConsumerIdentity.Witness in
#guard registryAsset interpretation context !=
  registryAsset interpretation { context with release.applicationPolicy := 70 }

/-! ### Creation -/

#guard accepts i (genesis 8001)
-- the state token named from another application is not the registry this seed opens
#guard !accepts i (genesis 8001 (minted := otherApplicationRegistry))
-- a staked configuration record
#guard !accepts i (genesis 8001 (output := { configuration registry 8001 with stakingCredential := some 5 }))
-- the configuration token minted twice
#guard !accepts i (genesis 8001 (quantity := 2))
-- the same registry's record created twice
#guard !accepts i (genesis 8001 (actions := [.createConfiguration seed 0, .createConfiguration seed 0]))
-- a retraction window on the record
#guard !accepts i (genesis 8002)

/-! ### The record is never spent

With a decoder that also reads the request's datum as a configuration, a fold of that request
is a spend of what the decoder calls a record: refused. With the ordinary decoder the same
fold is accepted. -/

/-- A configuration decoder that also reads the request datum 9001 as a record. Every
`Interpretation` carries `decodersDisjoint`, so this decoder cannot be one; it is a bare function. -/
private def overlapping : Nat → Option Configuration := fun raw =>
  if raw == 9001 then i.decodeConfiguration 8001 else i.decodeConfiguration raw

#guard accepts i (fold 15)
#guard recordsUnspentBy i.decodeConfiguration release (fold 15)
-- without the premise the fold of an admitted request spends what the decoder calls a record
#guard !recordsUnspentBy overlapping release (fold 15)
-- and the premise excludes exactly that decoder: the request datum 9001 decodes as a request
#guard (i.decode 9001).isSome && (overlapping 9001).isSome
theorem overlapping_is_not_disjoint :
    ¬ ∀ raw, i.decode raw ≠ none → overlapping raw = none := by
  intro disjoint
  have request : i.decode 9001 ≠ none := by decide
  have record : overlapping 9001 ≠ none := by decide
  exact record (disjoint 9001 request)

/-! ### A fold never spends a locator -/

private def locatorOutput : ObservedOutput :=
  ⟨⟨41, 1⟩, release.statePolicy, 1, .locator seed release.applicationPolicy,
    [(locatorAsset i.hash i.code registry, 1)], none⟩
private def unrelatedOutput : ObservedOutput := ⟨⟨41, 2⟩, 42, 1, .empty, [], none⟩

#guard fold .none i.hash i.code commit release clientFold
#guard fold .none i.hash i.code commit release
  { clientFold with spentOutputs := clientFold.spentOutputs ++ [unrelatedOutput] }
#guard !fold .none i.hash i.code commit release
  { clientFold with spentOutputs := clientFold.spentOutputs ++ [locatorOutput] }

/-! ### The consumer's genesis writes the locator -/

open CardanoKeri.ConsumerIdentity CardanoKeri.ConsumerIdentity.Witness in
private def bridged (tx : SingularApplicationHeld.Assets.TxView) (outputs : List ObservedOutput)
    (cfg : Singular.Config) : Bool :=
  (createRegistry interpretation context abstractRegistry cfg Witness.commit tx outputs).toOption.isSome

open CardanoKeri.ConsumerIdentity CardanoKeri.ConsumerIdentity.Witness in
#guard match input with
  | .ok q => bridged q.genesisTx q.genesisOutputs q.configuration
  | .error _ => false

-- a genesis that mints and writes the state token alone
open CardanoKeri.ConsumerIdentity CardanoKeri.ConsumerIdentity.Witness in
#guard match input with
  | .ok q => !bridged { q.genesisTx with mint := q.genesisTx.mint.take 1 }
      (q.genesisOutputs.take 1) q.configuration
  | .error _ => false

/-! ### The reader finds the registry by its assets -/

private def readerRequest : ReaderRequest :=
  ⟨0, registry, CardanoKeri.ConsumerIdentity.Bytes.aidOfCesr CardanoKeri.ConsumerIdentity.Bytes.Vectors.aidE⟩
private def locatorAt (opens : OutRef) (application : Nat) : ObservedOutput :=
  ⟨⟨41, 1⟩, release.statePolicy, 1, .locator opens application,
    [(locatorAsset i.hash i.code registry, 1)], none⟩
private def recordIn (tx : Nat) : ObservedOutput :=
  ⟨⟨tx, 8⟩, release.applicationPolicy, 1, .configuration parameters,
    [(configurationToken i.hash i.code release.applicationPolicy registry, 1)], none⟩
private def observing (locator record : ObservedOutput) : ReaderObservation :=
  ⟨.complete 0, some release, .complete [], .complete [locator], .complete [record],
    .complete [publicRegistry.state], .complete []⟩
private def read (observed : ReaderObservation) : ReaderAnswer :=
  readKey i.hash i.code commit i.decode readerRequest observed

-- a locator that opens this seed and this application, with the record from its transaction
#guard read (observing (locatorAt seed release.applicationPolicy) (recordIn 41)) ==
  .neverRegistered ⟨publicRegistry.state, []⟩
-- a locator that records another seed: the opening does not hash to the registry name
#guard read (observing (locatorAt ⟨999, 0⟩ release.applicationPolicy) (recordIn 41)) ==
  .refused (.locatorOpeningMismatch registry)
-- a locator that records another application
#guard read (observing (locatorAt seed (release.applicationPolicy + 1)) (recordIn 41)) ==
  .refused (.locatorForeignApplication (release.applicationPolicy + 1) release.applicationPolicy)
-- a record created in another transaction than the locator
#guard read (observing (locatorAt seed release.applicationPolicy) (recordIn 77)) ==
  .refused (.configurationOtherTransaction 41 77)

end CardanoKeri.Application.CreationChecks
