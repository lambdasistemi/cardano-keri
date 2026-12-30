import CardanoKeri.CheckpointCommitmentGoals
import CardanoKeri.CheckpointSystemEvidence

/-! A finite certificate interpreter for the existing Checkpoint system events.
The successful result carries its actual SysStep proof. Registry extensions
execute in the stored origin context. No new transition or receipt premise is
introduced into Checkpoint; this is an executable producer of its witnesses. -/
namespace CardanoKeri.Checkpoint

structure FoldCertificate where
  history : List CardanoKeri.Registry.Action
  unspent : Singular.EconomicUtxo
  transaction : Singular.EconomicTransaction

structure ReplayedFold (p : CardanoKeri.Registry.Params) (env : CardanoKeri.Registry.Env)
    (cfg : Singular.Config) (start : CardanoKeri.Registry.Sys) where
  receipt : CardanoKeri.Registry.FoldReceipt p env cfg
  history : CardanoKeri.Registry.History p env start receipt.before

def replayFold (rp : CardanoKeri.Registry.Params) (re : CardanoKeri.Registry.Env)
    (cfg : Singular.Config) (start : CardanoKeri.Registry.Sys)
    (reachable : CardanoKeri.Registry.Reach rp re cfg start) (certificate : FoldCertificate) :
    Except String (ReplayedFold rp re cfg start) :=
  match run : CardanoKeri.Registry.replay rp re start certificate.history with
  | .error why => .error why
  | .ok before =>
    match folded : CardanoKeri.Registry.fold rp before before.gen before.config.applicationPolicy
        certificate.unspent certificate.transaction with
    | .error why => .error why
    | .ok (flow, after) =>
      let history := CardanoKeri.Registry.replay_history rp re certificate.history run
      .ok {
        receipt := {
          before, after, unspent := certificate.unspent,
          transaction := certificate.transaction, flow,
          reachable := history.reachable reachable, executed := folded }
        history }

structure CertificateResult (current : CertifiedSys) (p : Params) (env : SystemEnv) where
  next : CertifiedSys
  event : SysStep p env current.state next.state
  checkpointFlow : Option Flow := none
  registryFlow : Option CardanoKeri.Registry.Flow := none

def completeCertificate (current : CertifiedSys) (p : Params) (env : SystemEnv)
    (aid : AID) (certificate : FoldCertificate) : Except String (CertificateResult current p env) := do
  match stored : current.state.pending aid with
  | none => throw "checkpoint-association-missing"
  | some association =>
    let folded ← replayFold association.origin.parameters association.origin.environment
      association.origin.configuration association.booked (current.pending aid association stored) certificate
    if checked : receiptFieldsB current.state aid association folded.receipt = true then
      let matching := (receiptFieldsB_iff current.state aid association folded.receipt stored
        (current.bound aid association stored) folded.history).mp checked
      let event : SysStep p env current.state (current.state.finish aid) :=
        .complete ⟨aid, association, folded.receipt, matching, rfl⟩
      pure {
        next := current.advance event, event,
        registryFlow := some folded.receipt.flow }
    else throw "checkpoint-receipt-mismatch"

def bookCertificate (current : CertifiedSys) (p : Params) (env : SystemEnv)
    (aid booker fee : Nat) (history : List CardanoKeri.Registry.Action)
    (booking : CardanoKeri.Registry.TerminationBooking) : Except String (CertificateResult current p env) := do
  match state : current.state.states aid with
  | .checkpointConvicted key =>
    match stored : current.state.origins aid with
    | none => throw "checkpoint-origin-missing"
    | some origin =>
      if empty : current.state.pending aid = none then
        match run : CardanoKeri.Registry.replay origin.parameters origin.environment origin.registered history with
        | .error why => throw why
        | .ok before =>
          match executed : CardanoKeri.Registry.bookTermination origin.parameters before aid booker fee booking with
          | .error why => throw why
          | .ok (flow, booked) =>
            match found : CardanoKeri.Registry.pendingAt booked booking.request.reference with
            | none => throw "checkpoint-booking-entry-missing"
            | some entry =>
              if fields : entry.booking = booking ∧ entry.payload.aid = aid ∧ (entry.payload.token = origin.token ∧
                  entry.payload.spend = ⟨booking.convictedReference, aid, key⟩ ∧
                  bookingSharesConviction current.state aid origin booking.convictedReference = true) then
                let association : PendingAssociation := {
                  origin, keyState := key, reference := booking.request.reference, entry, booked }
                let event : SysStep p env current.state (current.state.associate aid association) :=
                  .book ⟨aid, key, origin, before, booked, booker, fee, booking, flow, entry,
                    state, stored, empty, CardanoKeri.Registry.replay_history _ _ _ run,
                    executed, found, fields.1, fields.2.1, fields.2.2, rfl⟩
                pure { next := current.advance event, event, registryFlow := some flow }
              else throw "checkpoint-booking-binding"
      else throw "checkpoint-already-associated"
  | _ => throw "checkpoint-not-convicted"

def isRegistration : Action → Bool
  | .register _ _ => true
  | _ => false

def localCertificate (current : CertifiedSys) (p : Params) (env : SystemEnv)
    (aid : AID) (now : Slot) (action : Action) : Except String (CertificateResult current p env) := do
  if localAction : isRegistration action = false then
    match executed : stepFn p (env aid) action now (current.state.states aid) with
    | none => throw "checkpoint-local-refused"
    | some (flow, state) =>
      have nonregister : ∀ refund pool, action ≠ .register refund pool := by
        intro refund pool equal
        subst action
        contradiction
      let writer := current.state.localWriter (env aid) aid action
      if authorized : writer.isSome = true then
        if revealed : current.state.revealOpenB aid action = true then
          let event : SysStep p env current.state ((current.state.set aid state writer.join (state.producingSpend (env aid))).retireRevealed action) :=
            .local ⟨aid, action, now, flow, state, nonregister,
              (T7_step_iff_stepFn p (env aid)).mpr executed, ⟨revealed, authorized⟩, rfl⟩
          pure { next := current.advance event, event, checkpointFlow := some flow }
        else throw "checkpoint-commitment-not-open"
      else throw "checkpoint-rotation-writer-mismatch"
  else throw "checkpoint-registration-receipt-required"

/-- Open a commitment of the release's commitment program. -/
def openCertificate (current : CertifiedSys) (p : Params) (env : SystemEnv) (c : Commitment) :
    Except String (CertificateResult current p env) := do
  if free : current.state.commitments c.marker = none then
    if formed : c.wellFormed then
      let event : SysStep p env current.state
          { current.state with commitments := fun k => if k = c.marker then some c else current.state.commitments k } :=
        .openCommitment ⟨c, free, formed, rfl⟩
      pure { next := current.advance event, event }
    else throw "commitment-not-well-formed"
  else throw "commitment-marker-taken"

/-- Reveal an open commitment without a conviction, inside its window. -/
def revealCertificate (current : CertifiedSys) (p : Params) (env : SystemEnv) (marker : Marker) (now : Slot) :
    Except String (CertificateResult current p env) := do
  match found : current.state.commitments marker with
  | none => throw "commitment-not-open"
  | some c =>
    if window : c.eligibleAfter ≤ now ∧ now ≤ c.expiresAt then
      if named : c.marker = marker then
        let event : SysStep p env current.state (current.state.retire c.marker) :=
          .reveal ⟨c, now, named ▸ found, window.1, window.2, rfl⟩
        pure { next := current.advance event, event }
      else throw "commitment-marker-mismatch"
    else throw "commitment-outside-window"

/-- Sweep an open commitment strictly after its window. -/
def sweepCertificate (current : CertifiedSys) (p : Params) (env : SystemEnv) (marker : Marker) (now : Slot) :
    Except String (CertificateResult current p env) := do
  match found : current.state.commitments marker with
  | none => throw "commitment-not-open"
  | some c =>
    if expired : c.expiresAt < now then
      if named : c.marker = marker then
        let event : SysStep p env current.state (current.state.retire c.marker) :=
          .sweep ⟨c, now, named ▸ found, expired, rfl⟩
        pure { next := current.advance event, event }
      else throw "commitment-marker-mismatch"
    else throw "commitment-not-expired"

/-- Given a successful local conviction certificate, reading the submitted
checkpoint, payee, commitment and slot reconstructs the closing transition
to the returned state at that exact slot. -/
theorem local_certificate_conviction_occurs {current p env aid now payee c result}
    (ok : localCertificate current p env aid now (.convict payee c) = .ok result) :
    (ClosingEvent.convict aid payee now).Occurs p env current.state result.next.state c := by
  unfold localCertificate at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  next executed =>
    dsimp only at ok
    split at ok <;> try contradiction
    split at ok <;> try contradiction
    cases ok
    refine ⟨_, _, ?_, (T7_step_iff_stepFn p _).mpr executed, ⟨by assumption, by assumption⟩, rfl⟩
    intro refund pool same
    cases same

/-- Given a successful reveal certificate, the supplied marker identifies
the consumed commitment and the submitted reveal slot witnesses its transition. -/
theorem reveal_certificate_occurs {current p env marker now result}
    (ok : revealCertificate current p env marker now = .ok result) :
    ∃ c : Commitment, c.marker = marker ∧ (ClosingEvent.reveal now).Occurs p env current.state result.next.state c := by
  unfold revealCertificate at ok
  split at ok <;> try contradiction
  next c found =>
    split at ok <;> try contradiction
    next window =>
      split at ok <;> try contradiction
      next named =>
        cases ok
        exact ⟨c, named, named ▸ found, window.1, window.2, rfl⟩

/-- Given a successful sweep certificate, the supplied marker identifies
the consumed commitment and the submitted sweep slot witnesses its transition. -/
theorem sweep_certificate_occurs {current p env marker now result}
    (ok : sweepCertificate current p env marker now = .ok result) :
    ∃ c : Commitment, c.marker = marker ∧ (ClosingEvent.sweep now).Occurs p env current.state result.next.state c := by
  unfold sweepCertificate at ok
  split at ok <;> try contradiction
  next c found =>
    split at ok <;> try contradiction
    next expired =>
      split at ok <;> try contradiction
      next named =>
        cases ok
        exact ⟨c, named, named ▸ found, expired, rfl⟩

def registerCertificate (current : CertifiedSys) (p : Params) (env : SystemEnv)
    (aid : AID) (now : Slot) (refund pool : Nat)
    (rp : CardanoKeri.Registry.Params) (re : CardanoKeri.Registry.Env) (cfg : Singular.Config)
    (certificate : FoldCertificate) (booking : Singular.RegistrationBooking) (index : Nat) :
    Except String (CertificateResult current p env) := do
  if absent : current.state.leaves aid = .keyUnknown then
    if unbound : current.state.origins aid = none then
      match executed : stepFn p (env aid) (.register refund pool) now (current.state.states aid) with
      | none => throw "checkpoint-local-refused"
      | some (flow, state) =>
        let folded ← replayFold rp re cfg (CardanoKeri.Registry.Sys.init cfg) .init certificate
        let receipt := folded.receipt
        match alias : CardanoKeri.Registry.bindingAt receipt.after aid with
        | none => throw "checkpoint-registration-alias-missing"
        | some token =>
          match outputFound : receipt.transaction.outputs[index]? with
          | none => throw "checkpoint-registration-output-missing"
            | some output =>
            letI : BEq Singular.FoldMember := instBEqOfDecidableEq
            if booked : ¬ BookedFacts p rp booking now refund pool then
              throw "checkpoint-registration-facts-mismatch"
            else if fields : Singular.FoldMember.registration booking ∈
                Singular.foldMembers receipt.before.toWorld receipt.transaction ∧
                booking.request.key = aid ∧
                output.singularTags = [receipt.before.config.singularTag aid] ∧
                output.output.address = some booking.request.destination ∧
                output.output.datumValue = booking.request.datum ∧
                output.output.lovelace = booking.request.carrierAda then
              match initial : current.state.initialHistory (env aid) aid booking.request.datum with
              | none => throw "checkpoint-inception-writer-mismatch"
              | some inception => do
                let origin : Origin := {
                  parameters := rp, environment := re, configuration := cfg,
                  registered := receipt.after, token, inception, registrationRef := booking.request.reference,
                  carrierRef := ⟨receipt.transaction.identity, index⟩ }
                have delivered : DeliveredOrigin receipt booking aid origin := by
                  exact ⟨fields.1, fields.2.1, rfl, rfl, rfl, rfl, rfl, alias,
                    index, output, outputFound, rfl, fields.2.2.1, fields.2.2.2.1,
                    fields.2.2.2.2.1, fields.2.2.2.2.2⟩
                let event : SysStep p env current.state (current.state.installOrigin aid state origin) :=
                  .register ⟨aid, now, refund, pool, flow, state, rp, re, cfg, receipt, booking, origin,
                    absent, unbound, (T7_step_iff_stepFn p (env aid)).mpr executed, delivered, ⟨Decidable.of_not_not booked, initial⟩, rfl⟩
                pure {
                  next := current.advance event, event, checkpointFlow := some flow,
                  registryFlow := some receipt.flow }
            else throw "checkpoint-registration-delivery-mismatch"
    else throw "checkpoint-origin-already-bound"
  else throw "checkpoint-registration-leaf"

end CardanoKeri.Checkpoint
