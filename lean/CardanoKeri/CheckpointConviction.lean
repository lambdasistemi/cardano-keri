import CardanoKeri.Duplicity
import CardanoKeri.WitnessQuorum

namespace CardanoKeri.CheckpointDatum

/-- A threshold weight `num/den`. -/
abbrev Weight := Int × Int

/-- A KERI signing threshold, as `threshold.ak`'s `Threshold`. -/
inductive Threshold where
  | unweighted (m : Int)
  | weighted (clauses : List (List Weight))
  deriving Repr, DecidableEq, Inhabited, Lean.ToJson, Lean.FromJson

/-- The key material carried by the live checkpoint datum. -/
structure KeyMaterial where
  curKeys : List (List Nat)
  curThreshold : Threshold
  nextKeys : List (List Nat)
  nextThreshold : Threshold
  witnesses : List (List Nat)
  toad : Int
  deriving Repr, DecidableEq, Inhabited, Lean.ToJson, Lean.FromJson

end CardanoKeri.CheckpointDatum

namespace CardanoKeri.CheckpointConviction

/-- Key material of the decoded conviction input. Both thresholds use the
same domain as the authenticated event, including nested weighted groups. -/
structure TipKeys where
  curKeys : List (List Nat)
  curThreshold : Duplicity.Threshold
  nextKeys : List (List Nat)
  nextThreshold : Duplicity.Threshold
  witnesses : List (List Nat)
  toad : Int
  deriving Repr, DecidableEq, Lean.ToJson, Lean.FromJson

/-- The decoded input of a conviction. The current writer's content is bound
to its event opening. Only one previous establishment is carried forward.
`profile` is the rule of the registry that holds the checkpoint; it has no
default. The system machine ties it to the registry. The local, claimed,
suspended and registry machines take the tip they are given. -/
structure Tip where
  aid : Nat
  epoch : Nat
  sn : Nat
  keys : TipKeys
  previous : Option Duplicity.Predecessor
  writer : Duplicity.Content
  profile : Checkpoint.WitnessProfile
  deriving Repr, DecidableEq, Lean.ToJson, Lean.FromJson

/-- One decoded event with its own event-bound signature and receipt reads. -/
abbrev Rival := Duplicity.SignedEvent

/-- At a rotated checkpoint the mint judges one rival as the registry's advance
from the previous commitments would: the rival's own rules, and in a registry
with a fault bound the outgoing witness minimum. The authenticated writer and
rival must have distinct event digests. The identifier's derivation code is not read: nothing here
can see it, so a key that can rotate is judged as a digest of the inception is. -/
def accepts (tip : Tip) (rival : Rival) : Bool :=
  match tip.previous with
  | none => false
  | some previous =>
    tip.epoch != 0 && tip.aid == rival.event.aid && tip.sn == rival.event.sn &&
      tip.profile.rotation previous rival && decide (tip.writer.eventDigest ≠ rival.event.eventDigest)

/-- Given one decoded spend, it accepts exactly a conflicting rotation this
tip's registry would admit, at this identifier and sequence, with a carried
predecessor. -/
theorem accepts_iff (tip : Tip) (rival : Rival) :
    accepts tip rival = true ↔ ∃ previous, tip.previous = some previous ∧
      tip.epoch ≠ 0 ∧ tip.aid = rival.event.aid ∧ tip.sn = rival.event.sn ∧
      tip.profile.rotation previous rival = true ∧ tip.writer.eventDigest ≠ rival.event.eventDigest := by
  cases h : tip.previous <;> simp [accepts, h, and_assoc]

/-- Given a tip of a registry with a fault bound, when a rival carries fewer
receipts of the previous roster than the minimum, then it is not accepted. -/
theorem bounded_registry_refuses_rival_short_of_quorum {tip : Tip} {rival : Rival}
    {previous : Duplicity.Predecessor} {policy : JointWitnessRotation.Policy}
    (carried : tip.previous = some previous) (bounded : tip.profile = .joint policy)
    (short : (JointWitnessRotation.outgoing previous rival).length < policy.required previous.witnesses.length) :
    accepts tip rival = false := by
  have refused : tip.profile.rotation previous rival = false := by
    rw [bounded]
    show JointWitnessRotation.accepts policy previous rival = false
    unfold JointWitnessRotation.accepts
    rw [decide_eq_false (Nat.not_le.mpr short), Bool.and_false]
  simp [accepts, carried, refused]

structure Comparison where
  tip : Tip
  rival : Rival
  deriving Repr, DecidableEq, Lean.ToJson, Lean.FromJson

def Comparison.acceptsAt (comparison : Comparison) (epoch sn : Nat) : Bool :=
  comparison.tip.epoch == epoch && comparison.tip.sn == sn && accepts comparison.tip comparison.rival

end CardanoKeri.CheckpointConviction
