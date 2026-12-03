import CardanoKeri.CheckpointEventHistory
import CardanoKeri.Checkpoint

/-! Eligibility of a checkpoint history in a newly created registry.
The creation transaction fixes the fault bound. The booking transaction
authenticates inception, and each advance authenticates the spent checkpoint.
Receipt verification over signed bytes uses Duplicity's primitive interpretation. -/
namespace CardanoKeri.JointWitnessRotation
open Duplicity Checkpoint

structure Policy where
  maxEquivocators : Nat
  deriving Repr, DecidableEq

def Policy.required (policy : Policy) (poolSize : Nat) : Nat :=
  (poolSize + policy.maxEquivocators) / 2 + 1

/-- Given the creator's fault bound, when the roster has N members, then this
is the least count whose doubled value exceeds N plus the fault bound. -/
theorem required_minimum (policy : Policy) (n m : Nat) :
    policy.required n ≤ m ↔ n + policy.maxEquivocators < 2 * m := by
  unfold Policy.required
  omega

def outgoing (prior : Predecessor) (candidate : SignedEvent) : List Nat :=
  prior.witnesses.filter (verifiedSigners candidate.event candidate.receipts).contains

def accepts (policy : Policy) (prior : Predecessor) (candidate : SignedEvent) : Bool :=
  rotationValid prior candidate &&
    policy.required prior.witnesses.length ≤ (outgoing prior candidate).length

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
  if !witnesses.isEmpty && inceptionWrites aid event witnesses then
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

-- Given five old witnesses with tally five, four old receipts and one new
-- receipt on a complete handover qualify under F=1.
theorem full_replacement : admitted handover [10, 11, 12, 13, 20] = true := by decide
-- Incoming-only evidence meets ordinary validity but fails protected replay.
theorem incoming_only_refused : rotationValid start.predecessor (signedEvent handover [20]) = true ∧
    admitted handover [20] = false := by decide
example : admitted handover [10, 10, 11, 12, 20] = false := by decide
example : admitted handover [10, 11, 12, 13] = false := by decide
-- On the same roster, a threshold downgrade still needs four distinct receipts.
theorem threshold_only_rotation : admitted downgrade [10] = false ∧ admitted downgrade [10, 11, 12, 13] = true := by decide
-- Two ordinary-valid conflicting successors at sequence one: a genuine quorum
-- signs the first; one shared signer and incoming confirmations cannot admit the rival.
theorem competing_successors : rotationValid start.predecessor (signedEvent downgrade [10]) = true ∧
    admitted handover [10, 11, 12, 13, 20] = true ∧ admitted downgrade [10] = false := by decide
-- An ordinary witnessless inception cannot enroll or acquire eligibility later.
private def bare : EventHistory := .inception (signedEvent { inception with witnessThreshold := 0 } []) []
example : (replay registry 1 bare).isNone ∧
    (replay registry 1 (.rotation bare (signedEvent handover [20]))).isNone := by decide
-- Receipts on another event from the same old signers cannot confirm this handover.
example : accepts registry.policy start.predecessor
    { signedEvent handover [20] with receipts := (signedEvent handover [20]).receipts ++
        (signedEvent downgrade old).receipts } = false := by decide
end Stories
end CardanoKeri.JointWitnessRotation
