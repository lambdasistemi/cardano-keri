import CardanoKeri.CheckpointSystemHistory
import CardanoKeri.Checkpoint

/-! Eligibility of a checkpoint history in a newly created registry.
The creation transaction fixes the fault bound. The booking transaction
authenticates inception, and each advance authenticates the spent checkpoint.
Receipt verification over signed bytes uses Duplicity's primitive interpretation. -/
namespace CardanoKeri.JointWitnessRotation
open Duplicity Checkpoint

/-- The state type carries the registry's creation policy throughout its lifetime.
Only an eligible inception or an eligible successor constructs a checkpoint. -/
structure Registry where
  deployment : Deployment
  policy : Policy
  deriving Repr, DecidableEq

structure Tip (registry : Registry) where
  private mk ::
  history : EventHistory

def enroll (registry : Registry) (aid : Nat) (event : SignedEvent) (witnesses : List Nat) :
    Option (Tip registry) :=
  if witnessedInception aid event witnesses then
    some ⟨.inception event witnesses⟩
  else none

def advance {registry : Registry} (tip : Tip registry) (candidate : SignedEvent) : Option (Tip registry) :=
  if accepts registry.policy tip.history.predecessor candidate then
    some ⟨.rotation tip.history candidate⟩
  else none

def replay (registry : Registry) (aid : Nat) : EventHistory → Option (Tip registry)
  | .inception event witnesses => enroll registry aid event witnesses
  | .rotation previous event => (replay registry aid previous).bind (advance · event)

/-- Given an eligible prefix, replaying its extension makes exactly the live
advance decision. A missing prefix blocks the extension. -/
theorem replay_rotation (registry : Registry) (aid : Nat) (previous : EventHistory)
    (event : SignedEvent) :
    replay registry aid (.rotation previous event) =
      (replay registry aid previous).bind (advance · event) := rfl

/-- Given a roster and two signer sets, counting both sides counts at most
one per member plus a second count for each member in their intersection. -/
private theorem count_overlap (roster : List Nat) (a b : Nat → Bool) :
    (roster.filter a).length + (roster.filter b).length ≤
      roster.length + (roster.filter (fun w => a w && b w)).length := by
  induction roster with
  | nil => simp
  | cons w ws ih =>
    cases ha : a w <;> cases hb : b w <;> simp [ha, hb, List.filter] at * <;> omega

/-- Given conflicting rotations at the same predecessor, when at most F old
witnesses sign both, then the registry cannot accept both. For different
event digests at the disputed position the common-signature bound is the
historical non-equivocation assumption, including later witness-key exposure. -/
theorem incompatible_quorums (policy : Policy) (prior : Predecessor) (a b : SignedEvent)
    (bounded : (prior.witnesses.filter (fun w =>
      (verifiedSigners a.event a.receipts).contains w &&
      (verifiedSigners b.event b.receipts).contains w)).length ≤ policy.maxEquivocators)
    (first : accepts policy prior a = true) : accepts policy prior b = false := by
  cases hb : accepts policy prior b with
  | false => rfl
  | true =>
    exfalso
    simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at first hb
    have overlap := count_overlap prior.witnesses
      (verifiedSigners a.event a.receipts).contains (verifiedSigners b.event b.receipts).contains
    have lower := (required_minimum policy prior.witnesses.length
      (policy.required prior.witnesses.length)).mp (Nat.le_refl _)
    unfold outgoing at first hb
    omega

/-- Given a purported history, replay returns exactly that history precisely
when all its writer installations pass the fixed profile. -/
theorem replay_exact (r : Registry) (aid : AID) (h : EventHistory) :
    replay r aid h = if (WitnessProfile.joint r.policy).qualified aid h then some ⟨h⟩ else none := by
  induction h with
  | inception e ws => rfl
  | rotation prev e ih =>
    simp only [replay, ih, WitnessProfile.qualified, WitnessProfile.rotation]
    by_cases good : (WitnessProfile.joint r.policy).qualified aid prev = true <;>
      simp [good, advance]

/-- Given the independently opened inception in the booking transaction,
when the system selects its initial writer, its decision equals enrollment. -/
theorem registration_iff_enroll (r : Registry) (s : Sys) (env : Env) (aid : AID)
    (raw : Option Nat) (e : SignedEvent) (ws : List Nat)
    (policy : s.witnessProfile = .joint r.policy)
    (opened : env.initialHistory aid raw = some (.inception e ws)) :
    s.initialHistory env aid raw = some (.inception e ws) ↔ (enroll r aid e ws).isSome := by
  simp [Sys.initialHistory, opened, policy, WitnessProfile.inception, enroll]

/-- Given the spent live position and the opened candidate at its proposed
sequence, the system's rotation writer and live profile advance agree. -/
theorem rotation_iff_advance (r : Registry) (s : Sys) (env : Env) (aid : AID)
    (tip : Tip r) (live : Live) (e : SignedEvent)
    (policy : s.witnessProfile = .joint r.policy)
    (writer : s.writers aid = some tip.history) (state : s.states aid = .present live)
    (epoch : tip.history.epoch = live.epoch) (sn : tip.history.writer.event.sn = live.sn)
    (opened : env.rotationWriter aid live.epoch live.sn e.event.sn = some e) :
    s.rotationHistory env aid e.event.sn = some (.rotation tip.history e) ↔
      (advance tip e).isSome := by
  simp [Sys.rotationHistory, writer, state, epoch, sn, opened, policy, EventHistory.datum_commitments,
    WitnessProfile.rotation, advance]

/-- Each row supplies the non-witness reads for the actual checkpoint writer
at the corresponding position. Funding, time, and ledger availability are
independent of this witness eligibility decision. -/
inductive WriterReads (r : Registry) (aid : AID) : EventHistory → Type where
  | inception (e ws) (s : Sys) (env : Env) (raw : Option Nat)
      (deployment : s.deployment = r.deployment) (policy : s.witnessProfile = .joint r.policy)
      (opened : env.initialHistory aid raw = some (.inception e ws)) :
      WriterReads r aid (.inception e ws)
  | rotation {prev} (previous : WriterReads r aid prev) (e : SignedEvent) (s : Sys) (env : Env)
      (live : Live) (deployment : s.deployment = r.deployment) (policy : s.witnessProfile = .joint r.policy)
      (writer : s.writers aid = some prev) (state : s.states aid = .present live)
      (epoch : prev.epoch = live.epoch) (sn : prev.writer.event.sn = live.sn)
      (opened : env.rotationWriter aid live.epoch live.sn e.event.sn = some e) :
      WriterReads r aid (.rotation prev e)

def WriterReads.installs {r aid h} : WriterReads r aid h → Prop
  | .inception e ws s env raw .. => s.initialHistory env aid raw = some (.inception e ws)
  | .rotation (prev := prev) previous e s env .. => previous.installs ∧
      s.rotationHistory env aid e.event.sn = some (.rotation prev e)

/-- Given matching ledger reads at every position, the checkpoint can install
the entire writer sequence iff replay from inception qualifies its tip. -/
theorem installs_iff_replay {r aid h} (reads : WriterReads r aid h) :
    reads.installs ↔ (replay r aid h).isSome := by
  induction reads with
  | inception e ws s env raw _ policy opened =>
    exact registration_iff_enroll r s env aid raw e ws policy opened
  | @rotation prev previous e s env live _ policy writer state epoch sn opened ih =>
    have step := rotation_iff_advance r s env aid ⟨prev⟩ live e policy writer state epoch sn opened
    change previous.installs ∧ _ ↔ _
    rw [ih, step, replay_rotation, replay_exact]
    cases (WitnessProfile.joint r.policy).qualified aid prev <;> simp

/-- Given a reachable checkpoint in a protected deployment, its stored writer
always replays to that exact tip. Other transaction gates still apply. -/
theorem stored_writer_replays {p env s aid h} (reach : SysReach p env s)
    (stored : s.writers aid = some h) (r : Registry)
    (_deployment : s.deployment = r.deployment) (policy : s.witnessProfile = .joint r.policy) :
    (replay r aid h).map Tip.history = some h := by
  have qualified := reachable_writer_qualified reach stored
  rw [policy] at qualified
  simp [replay_exact, qualified]

section Stories
private def registry : Registry := ⟨7, ⟨1⟩⟩
private def old : List Nat := [10, 11, 12, 13, 14]
private def inception : Content :=
  ⟨1, 0, .inception, 0, [1], .count 1, [1], .count 1, [], [], 5, [], "inception"⟩
private def handover : Content :=
  ⟨1, 1, .rotation, 0, [1], .count 1, [2], .count 1, old, [20], 1, [], "handover"⟩
private def signedEvent (event : Content) (keys : List Nat) : SignedEvent :=
  ⟨event, true, [⟨1, event, true⟩], keys.map fun k => ⟨k, event, true⟩⟩
private def start : EventHistory := .inception (signedEvent inception old) old
private def admitted (event : Content) (keys : List Nat) : Bool :=
  (replay registry 1 (.rotation start (signedEvent event keys))).isSome
private def downgrade : Content := { handover with cuts := [], adds := [], eventDigest := "lower" }

/-- Given five old witnesses with tally five, four old receipts and one new
receipt on a complete handover qualify under F=1. -/
theorem full_replacement : admitted handover [10, 11, 12, 13, 20] = true := by decide
/-- Incoming-only evidence meets ordinary validity but fails protected replay. -/
theorem incoming_only_refused : rotationValid start.predecessor (signedEvent handover [20]) = true ∧
    admitted handover [20] = false := by decide
example : admitted handover [10, 10, 11, 12, 20] = false := by decide
example : admitted handover [10, 11, 12, 13] = false := by decide
/-- On the same roster, a threshold downgrade still needs four distinct receipts. -/
theorem threshold_only_rotation : admitted downgrade [10] = false ∧ admitted downgrade [10, 11, 12, 13] = true := by decide
/-- Two ordinary-valid conflicting successors at sequence one: a genuine quorum
signs the first; one shared signer and incoming confirmations cannot admit the rival. -/
theorem competing_successors : handover.sn = downgrade.sn ∧ handover.eventDigest ≠ downgrade.eventDigest ∧
    rotationValid start.predecessor (signedEvent downgrade [10]) = true ∧
    admitted handover [10, 11, 12, 13, 20] = true ∧ admitted downgrade [10] = false := by decide
-- An ordinary witnessless inception cannot enroll or acquire eligibility later.
private def bare : EventHistory := .inception (signedEvent { inception with witnessThreshold := 0 } []) []
example : (replay registry 1 bare).isNone ∧
    (replay registry 1 (.rotation bare (signedEvent handover [20]))).isNone := by decide
-- Receipts on another event from the same old signers cannot confirm this handover.
example : accepts registry.policy start.predecessor
    { signedEvent handover [20] with receipts := (signedEvent handover [20]).receipts ++
        (signedEvent downgrade old).receipts } = false := by decide
-- A published roster requires a tally in [1,N] and enough verified receipts.
example : (replay registry 1 (.inception (signedEvent { inception with witnessThreshold := 0 } []) old)).isNone ∧
    (replay registry 1 (.inception (signedEvent { inception with witnessThreshold := 6 } old) old)).isNone := by decide

private def first : Content := { handover with adds := [20, 21, 22] }
private def next : Content := { first with sn := 2, cuts := [], adds := [], keys := [2], eventDigest := "next" }
private def later (wits : List Nat) : SignedEvent :=
  ⟨next, true, [⟨2, next, true⟩], wits.map fun w => ⟨w, next, true⟩⟩

/-- Given one three-of-five outgoing handover, advancing accepts at F=0 and refuses at F=1. -/
theorem creation_bound_controls_advance :
    let extend := fun (r : Registry) =>
      ((replay r 1 start).bind (advance · (signedEvent first [10, 11, 12, 20]))).isSome
    extend ⟨8, ⟨0⟩⟩ = true ∧ extend registry = false := by decide

/-- Given a qualified handover from five to three, live and historical advance
require three from the resulting pool. An earlier gap blocks a valid later step. -/
theorem second_rotation_uses_installed_roster :
    let handedOver := EventHistory.rotation start (signedEvent first [10, 11, 12, 13, 20])
    let gap := EventHistory.rotation start (signedEvent first [20])
    ((replay registry 1 handedOver).bind (advance · (later [20, 21, 22]))).isSome ∧
    (replay registry 1 (.rotation handedOver (later [20, 21, 22]))).isSome ∧
    (replay registry 1 (.rotation handedOver (later [20, 21]))).isNone ∧
    (replay registry 1 (.rotation gap (later [20, 21, 22]))).isNone := by decide
end Stories
end CardanoKeri.JointWitnessRotation
