import CardanoKeri.AttestationFixtures
import CardanoKeri.DuplicityExamples
import CardanoKeri.RegistryGoals
/-! Connected economic registration, conviction and termination witnesses.
W5 covers the connected lifecycle, W6 the refused booking of a live
checkpoint; N1 excludes phantom alias bindings. There is no owner exit. -/
namespace CardanoKeri.Registry.Examples
set_option maxRecDepth 10000
set_option maxHeartbeats 2000000
def p : Params := {
  D := 5, Mc := 4, Mr := 2,
  hD := by decide }
def cfg : Singular.Config := {
  root := Singular.rootOf [], minimumTip := 1,
  processTime := 5, retractTime := 5, applicationPolicy := 7, activePolicy := 8,
  registryId := 9, registrationCost := 2, bookingWidth := 1 }
def env : Env := {
  bookingPolicy := Attestation.Fixtures.bookingPolicy,
  bookingTx := fun tx => if tx == 100 then
    some ⟨[⟨91, 0⟩], [], [(⟨7, 4⟩, 1), (Attestation.Fixtures.bookingPolicy.asset (.book 7 0 777 14), 1)], [7, 51]⟩
    else none,
  presentedConviction := fun aid => some ⟨⟨105, 0⟩, CheckpointConviction.Fixtures.comparison aid 1 1⟩,
  convictionReads := CardanoKeri.Attestation.Fixtures.convictionReads ⟨105, 0⟩ }
def unconvictedCarrier : Carrier := {
  aid := 11, token := 0,
  original := ⟨11, .active, 111, some 777⟩, convictedSpend := none, minAda := 4 }
def RegistrationJourney (registered : Sys) : Prop :=
  ∃ (b : Singular.RegistrationBooking) (booked : Sys)
    (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction)
    (f0 f1 : Flow),
    b.request.key = 11 ∧ b.request.destination = 111 ∧ b.request.datum = some 777 ∧
    b.request.reference = ⟨100, 0⟩ ∧ b.request.contents.lovelace = 17 ∧
    bookRegistration p env (Sys.init cfg) b = .ok (f0, booked) ∧
    fold p booked 0 cfg.applicationPolicy u tx = .ok (f1, registered)
def registrationTag : Singular.Approval :=
  { policy := cfg.applicationPolicy, edge := .insertActive, key := 11,
    owner := 42, destination := 111,
    assetName := Singular.applicationTagAssetName 11 42 111 0 }
def registrationRequest : Singular.RegistrationRequest :=
  let bare : Singular.RegistrationRequest := {
    reference := ⟨100, 0⟩, registryId := cfg.registryId, key := 11,
    refundAddress := 42, destination := 111, submittedAt := 1,
    registrationCost := 2, declaredTip := 1, carrierAda := 14, datum := some 777,
    contents := { lovelace := 17, applicationTags := [registrationTag], trieReadyTags := [] } }
  { bare with contents := { bare.contents with trieReadyTags := [bare.trieReadyTag cfg] } }
def registration : Singular.RegistrationBooking := {
  request := registrationRequest, interval := ⟨0, 1⟩,
  trieReadyTagsMinted := registrationRequest.contents.trieReadyTags,
  applicationTagsMinted := [registrationTag] }
def registrationBooked : Sys := { Sys.init cfg with registrations := [registration] }
def registered : Sys := {
  Sys.init cfg with
  gen := 1,
  config := { cfg with root := Singular.rootOf [(11, .known .active)] },
  trie := [(11, .known .active)], carriers := [unconvictedCarrier],
  bindings := [(11, 0)], nextToken := 1, treasury := 2 }
def checkpointConvicted : Sys := { registered with carriers := [(unconvictedCarrier.convicted env 11)] }
def registrationUnspent : Singular.EconomicUtxo :=
  [(registrationRequest.reference, Singular.registrationWitnessOutput registration),
   (⟨101, 0⟩, Singular.foldWitnessState cfg),
   (⟨101, 1⟩, Singular.foldWitnessOrdinary 1)]
def carrierOutput : Singular.EconomicOutput := {
  Singular.foldWitnessOrdinary 14 with
  output := { (Singular.foldWitnessOrdinary 14).output with
    address := some 111, datum := .inline, datumValue := some 777 },
  singularTags := [cfg.singularTag 11] }
def registrationTransaction : Singular.EconomicTransaction :=
  let outputs := [Singular.foldWitnessState registered.config,
    carrierOutput, Singular.foldWitnessOrdinary 1]
  { identity := 102, outputs := outputs,
    transaction := {
      inputs := [Singular.foldWitnessInput ⟨100, 0⟩,
        Singular.foldWitnessInput ⟨101, 0⟩, Singular.foldWitnessInput ⟨101, 1⟩],
      outputs := outputs.map (·.output), mint := [], signers := [], refunds := [],
      validity := some ⟨2, 3⟩, fee := 1, donation := 2 },
    trieReadyMint := registrationRequest.contents.trieReadyTags.map (fun tag => (tag, -1)),
    applicationMint := [(⟨registrationTag.policy, registrationTag.assetName⟩, -1)],
    singularMint := [(cfg.singularTag 11, 1)] }
def terminationRequest : Singular.TerminationRequest :=
  let bare : Singular.TerminationRequest := {
    reference := ⟨200, 0⟩, registryId := cfg.registryId, key := 11, destination := 111,
    declaredTip := 1, carrierAda := 2, singularTags := [cfg.singularTag 11],
    contents := { lovelace := 3, trieReadyTags := [], applicationTags := [] } }
  { bare with contents := { bare.contents with trieReadyTags := [bare.trieReadyTag cfg] } }
def termination : CardanoKeri.Registry.TerminationBooking := {
  convictedReference := ⟨105, 0⟩, position := ⟨1, 1⟩,
  request := terminationRequest, custodyInputs := [unconvictedCarrier.original],
  trieReadyTagsMinted := terminationRequest.contents.trieReadyTags }
def terminationEntry : TerminationEntry := {
  booking := termination, payload := {
    spend := termination.spend, aid := 11, token := 0, original := unconvictedCarrier.original,
    booker := 7, bookingFee := 1 } }

#guard (bookTermination p checkpointConvicted 11 7 1 { termination with convictedReference := ⟨106, 0⟩ }).toOption.isNone
#guard (bookTermination p checkpointConvicted 11 7 1 { termination with convictedReference := ⟨105, 1⟩ }).toOption.isNone
#guard (bookTermination p checkpointConvicted 11 7 1 { termination with position := ⟨2, 1⟩ }).toOption.isNone
#guard (bookTermination p checkpointConvicted 11 7 1 { termination with position := ⟨1, 2⟩ }).toOption.isNone

def terminationBooked : Sys := {
  checkpointConvicted with carriers := [], terminations := [terminationEntry] }
def terminationUnspent : Singular.EconomicUtxo :=
  Singular.terminationWitnessUnspent terminationBooked.toWorld 1
def terminationTransaction : Singular.EconomicTransaction :=
  Singular.terminationWitnessTransaction terminationBooked.toWorld termination 20 1 1
def keyTerminal : Sys := {
  terminationBooked with
  gen := 2,
  config := { cfg with root := Singular.rootOf [(11, .known .terminal)] },
  trie := [(11, .known .terminal)], terminations := [], treasury := 4 }
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

bookRegistration p env (Sys.init cfg) registration =
      .ok ({ deposited := 17 }, registrationBooked)
-/
theorem registration_booked :
    bookRegistration p env (Sys.init cfg) registration =
      .ok ({ deposited := 17 }, registrationBooked) := by
  unfold bookRegistration
  rw [show env.inception (Sys.init cfg).config.applicationPolicy registration = true by decide]
  simp [registrationShape, Singular.book,
    Singular.registrationBookingRefusal, Singular.registrationContentsShape,
    Singular.registrationApplicationTagValid, Singular.registrationDeclaredLovelace,
    registration, registrationRequest, registrationTag, cfg, p, env, Sys.init, Sys.toWorld,
    registrationBooked, Singular.Interval.valid, Singular.Interval.width,
    Singular.RegistrationRequest.trieReadyTag, Singular.RegistrationRequest.operation,
    bind, Except.bind, pure, Except.pure]
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

fold p registrationBooked 0 cfg.applicationPolicy registrationUnspent registrationTransaction =
      .ok ({ locked := [(11, 10)] }, registered)
-/
theorem registration_folded :
    fold p registrationBooked 0 cfg.applicationPolicy registrationUnspent registrationTransaction =
      .ok ({ locked := [(11, 10)] }, registered) := by
  simp +decide [
    Singular.foldMemberRefusal,
    Singular.foldPrerequisite,
    Singular.foldEffect,
    Singular.foldAccepted,
    Singular.foldMemberAt,
    Singular.foldMembers,
    Singular.foldLegacyRequest,
    Singular.foldProjectedRegistry,
    Singular.foldRemainingTerminations,
    Singular.foldRegistryEffect,
    Singular.foldBareValue,
    Singular.foldStateShape,
    Singular.foldCarrierRefusal,
    Singular.foldRoutingRefusal,
    Singular.economicLookup,
    Singular.economicSpent,
    Singular.observesRegistration,
    Singular.observesTermination,
    Singular.observesWorld,
    Singular.economicObservationRefusal,
    Singular.exactBurns,
    Singular.applicationTagIdentity,
    Singular.requestTagsBurned,
    Singular.inputsContainReference,
    Singular.inputPresenceRefusal,
    Singular.delta,
    Singular.assetDelta,
    Singular.refusal,
    Singular.emptyResult,
    Singular.combineResults,
    Singular.applyEdge,
    Singular.step,
    Singular.foldActions,
    Singular.batchConsumesCreated,
    Singular.batchConsumesCreated.go,
    Singular.foldBatch,
    registrationBooked,
    registration,
    registrationRequest,
    registrationTag,
    registrationTransaction,
    registrationUnspent,
    registered,
    unconvictedCarrier,
    carrierOutput,
    cfg,
    p,
    Sys.init,
    Sys.toWorld,
    fold,
    foldResult,
    installMember,
    Singular.foldWitnessInput,
    Singular.foldWitnessState,
    Singular.foldWitnessOrdinary,
    Singular.registrationWitnessOutput,
    Singular.Config.stateToken,
    Singular.Config.singularTag,
    Singular.trieGet,
    Singular.trieSet,
    BEq.beq,
    bind,
    Except.bind,
    pure,
    Except.pure]
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

convictCkpt env registered 11 = .ok ({}, checkpointConvicted)
-/
theorem conviction_success :
    convictCkpt env registered 11 = .ok ({}, checkpointConvicted) := by rfl
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

bookTermination p checkpointConvicted 11 7 1 termination =
      .ok ({ premium := some (7, 1), intoRequest := 3, bookingFee := 1 }, terminationBooked)
-/
theorem termination_booked :
    bookTermination p checkpointConvicted 11 7 1 termination =
      .ok ({ premium := some (7, 1), intoRequest := 3, bookingFee := 1 }, terminationBooked) := by
  have read : env.convictedSpend 11 = some termination.spend := by decide
  simp [Carrier.convicted, Carrier.st, read, bookTermination, carrierAt, checkpointConvicted, registered, unconvictedCarrier,
    termination, terminationRequest, terminationEntry, terminationBooked, p, cfg,
    Singular.bookTermination, Singular.terminationBookingRefusal, Singular.terminationContentsShape,
    Singular.terminationDeclaredLovelace, Singular.terminationCustody, Sys.toWorld, Sys.init,
    Singular.TerminationRequest.trieReadyTag, Singular.TerminationRequest.operation,
    Singular.Config.singularTag, Singular.Config.trieReadyTag,
    instBEqCkState, Singular.trieGet, bind, Except.bind, pure, Except.pure]
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

fold p terminationBooked 1 cfg.applicationPolicy terminationUnspent terminationTransaction =
      .ok ({}, keyTerminal)
-/
theorem termination_folded :
    fold p terminationBooked 1 cfg.applicationPolicy terminationUnspent terminationTransaction =
      .ok ({}, keyTerminal) := by
  simp +decide [
    Singular.foldMemberRefusal,
    Singular.foldPrerequisite,
    Singular.foldEffect,
    Singular.foldAccepted,
    Singular.foldMemberAt,
    Singular.foldMembers,
    Singular.foldLegacyRequest,
    Singular.foldProjectedRegistry,
    Singular.foldRemainingTerminations,
    Singular.foldRegistryEffect,
    Singular.foldBareValue,
    Singular.foldStateShape,
    Singular.foldCarrierRefusal,
    Singular.foldRoutingRefusal,
    Singular.economicLookup,
    Singular.economicSpent,
    Singular.observesRegistration,
    Singular.observesTermination,
    Singular.observesWorld,
    Singular.economicObservationRefusal,
    Singular.exactBurns,
    Singular.requestTagsBurned,
    Singular.inputsContainReference,
    Singular.inputPresenceRefusal,
    Singular.delta,
    Singular.assetDelta,
    Singular.refusal,
    Singular.emptyResult,
    Singular.combineResults,
    Singular.applyEdge,
    Singular.step,
    Singular.foldActions,
    Singular.batchConsumesCreated,
    Singular.batchConsumesCreated.go,
    Singular.foldBatch,
    terminationBooked,
    terminationEntry,
    termination,
    terminationRequest,
    terminationTransaction,
    terminationUnspent,
    keyTerminal,
    checkpointConvicted,
    pendingAt,
    Singular.terminationWitnessTransaction,
    Singular.terminationWitnessUnspent,
    Singular.terminationWitnessInputs,
    Singular.terminationWitnessFresh,
    Singular.worldRequestReferences,
    Singular.terminationWitnessResult,
    Singular.terminationWitnessOutput,
    registered,
    unconvictedCarrier,
    cfg,
    p,
    Sys.init,
    Sys.toWorld,
    fold,
    foldResult,
    installMember,
    Singular.foldWitnessInput,
    Singular.foldWitnessState,
    Singular.foldWitnessOrdinary,
    Singular.registrationWitnessOutput,
    Singular.Config.stateToken,
    Singular.Config.singularTag,
    Singular.trieGet,
    Singular.trieSet,
    BEq.beq,
    bind,
    Except.bind,
    pure,
    Except.pure]
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

RegistrationJourney registered
-/
theorem registration_journey : RegistrationJourney registered := by
  exact ⟨registration, registrationBooked, registrationUnspent, registrationTransaction,
    { deposited := 17 }, { locked := [(11, 10)] },
    rfl, rfl, rfl, rfl, rfl, registration_booked, registration_folded⟩
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

Reach p env cfg registrationBooked
-/
theorem registration_booked_reachable : Reach p env cfg registrationBooked :=
  Reach.next Reach.init (action := .bookRegistration registration) registration_booked
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

Reach p env cfg registered
-/
theorem registered_reachable : Reach p env cfg registered :=
  Reach.next registration_booked_reachable
    (action := .fold 0 cfg.applicationPolicy registrationUnspent registrationTransaction) registration_folded
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

Reach p env cfg checkpointConvicted
-/
theorem checkpoint_convicted_reachable : Reach p env cfg checkpointConvicted :=
  Reach.next registered_reachable (action := .convictCkpt 11) conviction_success
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

Reach p env cfg terminationBooked
-/
theorem termination_booked_reachable : Reach p env cfg terminationBooked :=
  Reach.next checkpoint_convicted_reachable (action := .bookTermination 11 7 1 termination) termination_booked
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

Reach p env cfg keyTerminal
-/
theorem key_terminal_reachable : Reach p env cfg keyTerminal :=
  Reach.next termination_booked_reachable
    (action := .fold 1 cfg.applicationPolicy terminationUnspent terminationTransaction) termination_folded
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

∃ registered afterConviction booked terminal,
      ∃ (b : CardanoKeri.Registry.TerminationBooking) (u : Singular.EconomicUtxo)
        (tx : Singular.EconomicTransaction) (f : Flow),
      RegistrationJourney registered ∧
      convictCkpt env registered 11 = .ok ({}, afterConviction) ∧
      carrierAt afterConviction 11 = some (unconvictedCarrier.convicted env 11) ∧
      Singular.trieGet afterConviction.trie 11 = .known .active ∧
      b.request.reference = ⟨200, 0⟩ ∧
      bookTermination p afterConviction 11 7 1 b =
        .ok ({ premium := some (7, 1), intoRequest := 3, bookingFee := 1 }, booked) ∧
      Singular.worldSingularSupply booked.toWorld 11 = 1 ∧
      fold p booked booked.gen cfg.applicationPolicy u tx = .ok (f, terminal) ∧
      Singular.trieGet terminal.trie 11 = .known .terminal ∧
      Singular.worldSingularSupply terminal.toWorld 11 = 0 ∧
      tx.transaction.donation = 2 ∧ Singular.foldCarrierLovelace tx.outputs = 0 ∧
      pendingAt terminal ⟨200, 0⟩ = none
-/
theorem W5_connected_termination :
    ∃ registered afterConviction booked terminal,
      ∃ (b : CardanoKeri.Registry.TerminationBooking) (u : Singular.EconomicUtxo)
        (tx : Singular.EconomicTransaction) (f : Flow),
      RegistrationJourney registered ∧
      convictCkpt env registered 11 = .ok ({}, afterConviction) ∧
      carrierAt afterConviction 11 = some (unconvictedCarrier.convicted env 11) ∧
      Singular.trieGet afterConviction.trie 11 = .known .active ∧
      b.request.reference = ⟨200, 0⟩ ∧
      bookTermination p afterConviction 11 7 1 b =
        .ok ({ premium := some (7, 1), intoRequest := 3, bookingFee := 1 }, booked) ∧
      Singular.worldSingularSupply booked.toWorld 11 = 1 ∧
      fold p booked booked.gen cfg.applicationPolicy u tx = .ok (f, terminal) ∧
      Singular.trieGet terminal.trie 11 = .known .terminal ∧
      Singular.worldSingularSupply terminal.toWorld 11 = 0 ∧
      tx.transaction.donation = 2 ∧ Singular.foldCarrierLovelace tx.outputs = 0 ∧
      pendingAt terminal ⟨200, 0⟩ = none := by
  refine ⟨registered, checkpointConvicted, terminationBooked, keyTerminal, termination,
    terminationUnspent, terminationTransaction, {}, registration_journey, conviction_success, ?_⟩
  exact ⟨by decide, by decide, rfl, termination_booked, by decide,
    termination_folded, by decide, by decide, by decide, by decide, by decide⟩

/-- Given the registered checkpoint of this module: reachable, its carrier live
(alive, not convicted).
When a booker presents the termination booking of this module for it.
Then the booking is refused with `keri-conviction-required`, and the carrier,
its minimum ADA and its active registry key are all still there. This is the
reachable witness of `checkpoint_not_convicted_cannot_book`: there is no owner exit, so a live
checkpoint cannot be booked for termination. -/
theorem W6_unconvicted_booking_refused :
    Reach p env cfg registered ∧ carrierAt registered 11 = some unconvictedCarrier ∧
      unconvictedCarrier.st = .checkpointNotConvicted ∧
      bookTermination p registered 11 7 1 termination = .error "keri-conviction-required" ∧
      minAdaAt registered 11 = 4 ∧ Singular.trieGet registered.trie 11 = .known .active := by
  exact ⟨registered_reachable, rfl, rfl,
    checkpoint_not_convicted_cannot_book p registered 11 7 1 termination unconvictedCarrier rfl rfl, rfl, rfl⟩
/-- Given the complete parameters and hypotheses:

No additional local parameters; use the definitions in this module.

When observe the Registry transition, projection or custody relation named by this theorem.
Then the complete conclusion is:

¬ WellFormed p { Sys.init cfg with bindings := [(11, 0)], nextToken := 1 }
-/
theorem phantom_binding_not_wellFormed :
    ¬ WellFormed p { Sys.init cfg with bindings := [(11, 0)], nextToken := 1 } := by
  intro h
  have leaf := (h.bindingDomain 11).mp ⟨0, rfl⟩
  simp [Sys.init, Singular.trieGet] at leaf
end CardanoKeri.Registry.Examples
