import CardanoKeri.ApplicationGoals
import CardanoKeri.ConsumerGoals
import SingularApplicationHeld.StateApplicationStatements
import SingularApplicationHeld.ReaderStatements

/-! The creation of a KERI registry under design E, as statements.

A registry's state token is named from its seed and the application it is opened with
(`State { seed, application }`) under the one state script of the release; a locator token
beside it records that opening; the application's configuration record is created once, with
no stake credential, and is never spent. Each theorem is the Given/When/Then of one invariant
of the creation: the state name opens the seed and the application, the registry is derived
from the seed, the configuration token is minted once, the record is unstaked and
unspendable, a fold never spends the locator, the consumer's name includes the application,
genesis writes the locator, and a reader that finds a registry by asset finds the opening its
name commits to. -/
namespace CardanoKeri.Application
open Singular SingularApplicationHeld

/-- **The registry is derived from the seed.**
Given a release and a seed.
When the registry a creation of that seed opens is read.
Then it is the state token of the release's state script named from the seed and the
release's own application policy (`State { seed, application }`); the creation action
names a seed and an output index and carries no registry. -/
theorem creation_registry_is_derived_from_seed (i : Interpretation) (release : PublishedRelease)
    (seed : OutRef) :
    openedRegistry i release seed =
      ⟨release.statePolicy, i.hash (i.code (.state seed release.applicationPolicy))⟩ := rfl

/-- **What an accepted creation establishes.**
Given a creation the KERI application accepts, for a seed and an output.
When it is read.
Then the seed is spent exactly once; the state script runs; the state token of the
registry the seed opens (named from the seed and the application's own policy) is
minted exactly once; the application's configuration token of that registry is
minted exactly once; the transaction carries exactly one creation for that seed; and
the output is a configuration record of that registry: at the application address,
with no stake credential, with a configuration datum of valid parameters, holding
exactly that one token. -/
theorem creation_inversion (i : Interpretation) (release : PublishedRelease) (seed : OutRef)
    (output : ObservedOutput) (o : Observation)
    (ok : createConfiguration i release seed output o = true) :
    o.assets.spent.count seed = 1 ∧ o.assets.invoked.contains release.statePolicy = true ∧
    SingularApplicationHeld.Assets.mintQty o.assets (openedRegistry i release seed) = 1 ∧
    SingularApplicationHeld.Assets.mintQty o.assets
      (configurationAsset i release (openedRegistry i release seed)) = 1 ∧
    creationsOf seed o = 1 ∧
    output.credential = release.applicationCredential ∧ output.stakingCredential = none ∧
    (∃ c, configurationDatum i output = some c ∧ parametersValid c.parameters = true) ∧
    exactAssets output [(configurationAsset i release (openedRegistry i release seed), 1)] = true := by
  unfold createConfiguration configurationShape at ok
  simp only [Bool.and_eq_true, beq_iff_eq, Option.isSome_iff_exists] at ok
  obtain ⟨⟨⟨⟨⟨⟨⟨⟨⟨credential, stake⟩, ⟨c, record⟩⟩, assets⟩, valid⟩, spent⟩, invoked⟩, state⟩,
    configuration⟩, once⟩ := ok
  refine ⟨spent, invoked, state, configuration, once, credential, stake, ⟨c, record, ?_⟩, assets⟩
  rw [record] at valid
  exact valid

/-- **A creation whose state token is not minted exactly once is refused.**
Given a creation in whose transaction the state token of the registry the seed opens
is not minted exactly once.
When the creation is judged.
Then it is refused. -/
theorem creation_refuses_unminted_state (i : Interpretation) (release : PublishedRelease)
    (seed : OutRef) (output : ObservedOutput) (o : Observation)
    (unminted : SingularApplicationHeld.Assets.mintQty o.assets (openedRegistry i release seed) ≠ 1) :
    createConfiguration i release seed output o = false := by
  cases h : createConfiguration i release seed output o
  · rfl
  · exact absurd (creation_inversion i release seed output o h).2.2.1 unminted

/-- **A state token named from another application, or another seed, is refused.**
Given a creation whose transaction mints a state token under the state script named
from any seed and application other than this seed and the release's own application,
and does not mint the one this seed and application name.
When the creation is judged.
Then it is refused: the name must open the spent seed and the application's own
policy. -/
theorem creation_refuses_other_opening (i : Interpretation) (release : PublishedRelease)
    (seed : OutRef) (output : ObservedOutput) (o : Observation)
    (seed' : OutRef) (application' : Nat)
    (_other : (seed', application') ≠ (seed, release.applicationPolicy))
    (_minted : SingularApplicationHeld.Assets.mintQty o.assets
      (stateAsset i.hash i.code release seed' application') = 1)
    (genuineAbsent : SingularApplicationHeld.Assets.mintQty o.assets (openedRegistry i release seed) = 0) :
    createConfiguration i release seed output o = false :=
  creation_refuses_unminted_state i release seed output o (by omega)

/-- **A state token minted only under another policy is refused.**
Given a creation whose transaction mints a token under a policy other than the
release's state script, with the name the seed opens, and not the state token itself.
When the creation is judged.
Then it is refused. -/
theorem creation_refuses_foreign_state_policy (i : Interpretation) (release : PublishedRelease)
    (seed : OutRef) (output : ObservedOutput) (o : Observation) (foreign : TokenId)
    (_sameName : foreign.name = (openedRegistry i release seed).name)
    (_otherPolicy : foreign.policy ≠ release.statePolicy)
    (_minted : SingularApplicationHeld.Assets.mintQty o.assets foreign = 1)
    (genuineAbsent : SingularApplicationHeld.Assets.mintQty o.assets (openedRegistry i release seed) = 0) :
    createConfiguration i release seed output o = false :=
  creation_refuses_unminted_state i release seed output o (by omega)

/-- **A staked configuration record is refused.**
Given a creation whose configuration output carries a stake credential.
When the creation is judged.
Then it is refused. -/
theorem creation_refuses_stake_credential (i : Interpretation) (release : PublishedRelease)
    (seed : OutRef) (output : ObservedOutput) (o : Observation)
    (staked : output.stakingCredential ≠ none) :
    createConfiguration i release seed output o = false := by
  cases h : createConfiguration i release seed output o
  · rfl
  · exact absurd (creation_inversion i release seed output o h).2.2.2.2.2.2.1 staked

/-- **The configuration token is minted exactly once.**
Given a creation whose transaction mints the application's configuration token of
the registry the seed opens in any quantity other than one, such as two.
When the creation is judged.
Then it is refused. -/
theorem creation_refuses_other_configuration_quantity (i : Interpretation)
    (release : PublishedRelease) (seed : OutRef) (output : ObservedOutput) (o : Observation)
    (quantity : SingularApplicationHeld.Assets.mintQty o.assets
      (configurationAsset i release (openedRegistry i release seed)) ≠ 1) :
    createConfiguration i release seed output o = false := by
  cases h : createConfiguration i release seed output o
  · rfl
  · exact absurd (creation_inversion i release seed output o h).2.2.2.1 quantity

/-- **Two creations for one registry are refused.**
Given a transaction whose actions create the configuration record of the same
seed's registry more than once.
When any of its creations is judged.
Then it is refused: a registry gets one configuration record. -/
theorem creation_refuses_second_creation (i : Interpretation) (release : PublishedRelease)
    (seed : OutRef) (output : ObservedOutput) (o : Observation)
    (twice : 1 < creationsOf seed o) :
    createConfiguration i release seed output o = false := by
  cases h : createConfiguration i release seed output o
  · rfl
  · have once := (creation_inversion i release seed output o h).2.2.2.2.1
    omega

/-- **A configuration record has no retraction window.**
Given a configuration record whose parameters have a positive `retractTime`.
When it is created.
Then the creation is refused. -/
theorem configuration_refuses_retraction (i : Interpretation) (release : PublishedRelease)
    (seed : OutRef) {output : ObservedOutput} (o : Observation)
    {c : Configuration} (hc : configurationDatum i output = some c)
    (positive : c.parameters.retractTime ≠ 0) :
    createConfiguration i release seed output o = false := by
  simp [createConfiguration, hc, parametersValid, positive]

/-- **A configuration record is never spent.**
Given a transaction with an input at the application address whose datum is a
configuration record, whatever actions and redeemers the transaction carries.
When the KERI application judges it.
Then it is refused. -/
theorem configuration_record_unspendable (i : Interpretation) (env : Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (o : Observation) (record : ObservedOutput)
    (member : record ∈ o.inputs) (atApplication : record.credential = release.applicationCredential)
    {c : Configuration} (isRecord : configurationDatum i record = some c) :
    accepted i env rp cp release o = false := by
  cases h : accepted i env rp cp release o
  · rfl
  · exfalso
    simp only [accepted, Bool.and_eq_true] at h
    have unspent := List.all_eq_true.mp h.1.1.1.1.1 record member
    unfold configurationDatum at isRecord
    simp [atApplication, isRecord] at unspent

/-! ## The fold, the locator and the reader -/

/-- **A KERI fold that also spends the locator is refused.**
Given a fold of a registry that spends, besides the registry's state output, an output
at the state script whose datum is a locator.
When the state script judges the fold.
Then it is refused: a fold never spends a locator, so the opening a registry's name
commits to stays readable for the life of the registry. -/
theorem fold_refuses_locator (i : Interpretation) (commit : TrieCommit) (release : PublishedRelease)
    (observation : FoldObservation) (locator : ObservedOutput) (seed : OutRef) (application : Nat)
    (member : locator ∈ observation.spentOutputs) (atState : locator.credential = release.statePolicy)
    (isLocator : locator.datum = .locator seed application) :
    SingularApplicationHeld.fold .none i.hash i.code commit release observation = false :=
  StateApplicationStatements.fold_refuses_locator_input i.hash i.code commit release observation
    locator seed application member atState isLocator

/-- **A registry created through the consumer's bridge has its locator and its configuration
token.**
Given a registry the consumer's bridge created from a genesis observation.
When the genesis outputs are read.
Then one output holds the locator of the registry: alone with its token, at the state script,
with no stake credential, with the datum that records the context's seed and its release's
application; and the configuration token of the application for that registry is minted once. -/
theorem createRegistry_writes_locator (i : ConsumerIdentity.Interpretation)
    (c : ConsumerIdentity.Context) (abstractRegistry : TokenId → Nat) (cfg : Config)
    (commit : TrieCommit) (tx : SingularApplicationHeld.Assets.TxView)
    (outputs : List ObservedOutput) (result : ConsumerIdentity.CreatedRegistry)
    (accepted : ConsumerIdentity.createRegistry i c abstractRegistry cfg commit tx outputs = .ok result) :
    (∃ locator ∈ outputs,
      locatorShape c.release (locatorAsset i.hash i.code (ConsumerIdentity.registryAsset i c)) locator = true ∧
      locator.datum = .locator c.seed c.release.applicationPolicy) ∧
    SingularApplicationHeld.Assets.mintQty tx
      (configurationToken i.hash i.code c.release.applicationPolicy
        (ConsumerIdentity.registryAsset i c)) = 1 := by
  have exact := ConsumerIdentity.createRegistry_exact i c abstractRegistry cfg commit tx outputs result accepted
  have written := StateApplicationStatements.genesis_writes_state_and_locator i.hash i.code commit
    c.release c.seed c.release.applicationPolicy tx outputs exact.2.1
  have mint := StateApplicationStatements.genesis_mints_configuration i.hash i.code commit
    c.release c.seed c.release.applicationPolicy tx outputs exact.2.1
  refine ⟨?_, mint⟩
  obtain ⟨locator, only⟩ := List.length_eq_one_iff.mp written.2.2.2.2.2.2.1
  have member : locator ∈ outputs.filter fun output =>
      quantity output (locatorAsset i.hash i.code
        (stateAsset i.hash i.code c.release c.seed c.release.applicationPolicy)) > 0 := by
    rw [only]; simp
  obtain ⟨inOutputs, positive⟩ := List.mem_filter.mp member
  have shape := written.2.2.2.2.2.2.2 locator inOutputs (by simpa using positive)
  exact ⟨locator, inOutputs, by simpa [ConsumerIdentity.registryAsset] using shape.1, shape.2⟩

/-- **A registry the consumer's context names was opened with the context's seed and
application.**
Given a reachable public history, a registry in it whose identity is the one the consumer's
context names, and the finite encoding and collision premises over the two State preimages of
the registry's genesis and of the context.
When the registry's genesis is read from the history's genesis log.
Then that genesis spent the context's seed and was opened with the context's release's
application: the locator a reader finds by asset records exactly the opening the name
commits to, and a locator that opens another seed or application is not this registry's. -/
theorem registry_named_by_context_was_opened_by_it (i : ConsumerIdentity.IdentityInterpretation)
    (c : ConsumerIdentity.Context) (commit : TrieCommit) (world : CandidateWorld)
    (reachable : CandidateReachable i.hash i.code commit c.release world)
    (registry : PublicRegistry) (member : registry ∈ world.registries)
    (named : registry.identity = ConsumerIdentity.registryAsset i c)
    (encoding : FiniteEncoding i.code
      [.state registry.seed registry.application, .state c.seed c.release.applicationPolicy])
    (collision : FiniteCollisionFree i.hash i.code
      [.state registry.seed registry.application, .state c.seed c.release.applicationPolicy]) :
    registry.seed = c.seed ∧ registry.application = c.release.applicationPolicy := by
  obtain ⟨seed, view, outputs, logged, accepted, identity, seedEq, _⟩ :=
    StateApplicationStatements.application_fixed_for_life i.hash i.code commit c.release world
      reachable registry member
  have names : (stateAsset i.hash i.code c.release registry.seed registry.application).name =
      (stateAsset i.hash i.code c.release c.seed c.release.applicationPolicy).name := by
    have same := congrArg TokenId.name (identity.symm.trans named)
    rw [seedEq]
    exact same
  have opened := encoding _ (by simp) _ (by simp) (collision _ (by simp) _ (by simp) names)
  injection opened with seeds applications
  exact ⟨seeds, applications⟩

/-! ## The reader finds a registry by its assets

Singular's reader reads the locator by asset, then the configuration, then the state. Under
KERI's release and interpretation it refuses a locator whose recorded opening does not hash
to the registry's name, a locator of another application, and a configuration that was not
created in the locator's transaction. These are Singular's reader statements
(`ReaderStatements`) instantiated at KERI's hash, codec and request decoder; the first adds the
step from a name that differs to a seed that differs. -/

/-- **The reader refuses a locator that opens another seed.**
Given a reader request for the registry a deployment names, a complete observation whose one
locator is recognised and records an opening of another seed under the release's application,
and the finite encoding and collision premises over the two State preimages.
When the reader reads the observation.
Then it refuses it: the locator does not open the registry name. -/
theorem reader_refuses_locator_opening_another_seed (i : Interpretation) (commit : TrieCommit)
    (request : ReaderRequest) (observed : ReaderObservation) (release : PublishedRelease)
    (seed seed' : OutRef) (locator : ObservedOutput)
    (named : request.registry = Deployment.registry i ⟨release, seed⟩)
    (_network : observed.network = .complete request.network)
    (_release : observed.release = some release)
    (_policy : request.registry.policy = release.statePolicy)
    (_outputs : observed.activeOutputs = .complete [])
    (_locator : observed.locator = .complete [locator])
    (_recognised : recognizeReaderLocator i.hash i.code release request.registry locator = true)
    (_opening : locatorOpening locator = some (seed', release.applicationPolicy))
    (other : seed' ≠ seed)
    (encoding : FiniteEncoding i.code
      [.state seed' release.applicationPolicy, .state seed release.applicationPolicy])
    (collision : FiniteCollisionFree i.hash i.code
      [.state seed' release.applicationPolicy, .state seed release.applicationPolicy]) :
    readKey i.hash i.code commit i.decode request observed =
      .refused (.locatorOpeningMismatch request.registry) := by
  have mismatch : stateAsset i.hash i.code release seed' release.applicationPolicy ≠ request.registry := by
    intro same
    rw [named] at same
    have names := congrArg TokenId.name same
    have opened := encoding _ (by simp) _ (by simp) (collision _ (by simp) _ (by simp) names)
    injection opened with seeds _
    exact other seeds
  exact ReaderStatements.locator_opening_mismatch i.hash i.code commit i.decode request observed
    release locator seed' _network _release _policy _outputs _locator _recognised _opening mismatch

/-- **The reader refuses a locator of another application.**
Given a complete observation whose one locator is recognised and records an opening under an
application other than the release's.
When the reader reads the observation.
Then it refuses it, whatever the rest of the evidence says. -/
theorem reader_refuses_locator_of_another_application (i : Interpretation) (commit : TrieCommit)
    (request : ReaderRequest) (observed : ReaderObservation) (release : PublishedRelease)
    (locator : ObservedOutput) (seed : OutRef) (application : Nat)
    (network : observed.network = .complete request.network)
    (published : observed.release = some release)
    (policy : request.registry.policy = release.statePolicy)
    (outputs : observed.activeOutputs = .complete [])
    (found : observed.locator = .complete [locator])
    (recognised : recognizeReaderLocator i.hash i.code release request.registry locator = true)
    (opening : locatorOpening locator = some (seed, application))
    (foreign : application ≠ release.applicationPolicy) :
    readKey i.hash i.code commit i.decode request observed =
      .refused (.locatorForeignApplication application release.applicationPolicy) :=
  ReaderStatements.locator_foreign_application i.hash i.code commit i.decode request observed
    release locator seed application network published policy outputs found recognised opening foreign

/-- **The reader refuses a configuration not created in the locator's transaction.**
Given a complete observation whose locator opens the registry and whose one recognised
configuration was created in another transaction than the locator.
When the reader reads the observation.
Then it refuses it. -/
theorem reader_refuses_configuration_of_another_transaction (i : Interpretation)
    (commit : TrieCommit) (request : ReaderRequest) (observed : ReaderObservation)
    (release : PublishedRelease) (locator configuration : ObservedOutput) (seed : OutRef)
    (network : observed.network = .complete request.network)
    (published : observed.release = some release)
    (policy : request.registry.policy = release.statePolicy)
    (outputs : observed.activeOutputs = .complete [])
    (found : observed.locator = .complete [locator])
    (recognised : recognizeReaderLocator i.hash i.code release request.registry locator = true)
    (opening : locatorOpening locator = some (seed, release.applicationPolicy))
    (opened : stateAsset i.hash i.code release seed release.applicationPolicy = request.registry)
    (configured : observed.configuration = .complete [configuration])
    (shape : recognizeReaderConfiguration i.hash i.code release request.registry configuration = true)
    (other : configuration.reference.tx ≠ locator.reference.tx) :
    readKey i.hash i.code commit i.decode request observed =
      .refused (.configurationOtherTransaction locator.reference.tx configuration.reference.tx) :=
  ReaderStatements.configuration_other_transaction i.hash i.code commit i.decode request observed
    release locator configuration seed network published policy outputs found recognised opening
    opened configured shape other

end CardanoKeri.Application
