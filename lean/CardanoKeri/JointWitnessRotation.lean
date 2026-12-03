import CardanoKeri.Duplicity

/-! Candidate registry profile for #627, restricted to ordinary rotations.
The caller supplies the registry's outgoing quorum for the authenticated
predecessor pool. Signature and event-byte binding use the primitive
interpretation of Duplicity. Wire encodings for removed-witness receipts,
configuration custody, inception eligibility and migration are open. -/
namespace CardanoKeri.JointWitnessRotation
open Duplicity

/-- Apply the incoming rotation rule, then count distinct outgoing witnesses
whose verified receipts bind this very event. The predecessor roster and
registry quorum are inputs independent of the candidate's new threshold. -/
def accepts (required maxEquivocators : Nat) (prior : Predecessor) (candidate : SignedEvent) : Bool :=
  let signers := verifiedSigners candidate.event candidate.receipts
  rotationValid prior candidate && prior.witnesses.length + maxEquivocators < 2 * required &&
    required ≤ (prior.witnesses.filter signers.contains).length

section
private def priorPool : Predecessor := ⟨1, 0, false, [1], .count 1, [10, 11, 12, 13]⟩
private def handover : Content :=
  ⟨1, 1, .rotation, 0, [1], .count 1, [2], .count 1,
   priorPool.witnesses, [20], 1, [], "handover"⟩
private def withReceipts (keys : List Nat) : SignedEvent :=
  ⟨handover, true, [⟨1, handover, true⟩], keys.map fun k => ⟨k, handover, true⟩⟩

-- A complete handover has both quorums on the very same event.
example : accepts 3 1 priorPool (withReceipts [10, 11, 12, 20]) = true := by decide
-- Incoming-only evidence qualifies under ordinary KERI and fails the registry profile.
example : rotationValid priorPool (withReceipts [20]) = true ∧
    accepts 3 1 priorPool (withReceipts [20]) = false := by decide
example : accepts 3 1 priorPool (withReceipts [10, 10, 11, 20]) = false := by decide
example : accepts 3 1 priorPool (withReceipts [10, 11, 12]) = false := by decide
example : accepts 2 1 priorPool (withReceipts [10, 11, 20]) = false := by decide
end
end CardanoKeri.JointWitnessRotation
