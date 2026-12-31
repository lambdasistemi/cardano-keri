import CardanoKeri.ConvictionQuorumExamples

/-! Decoded inputs for the conviction predicate in a registry with a fault bound, F = 1 over four
earlier witnesses, so the minimum is 3. Each row changes one thing and says whether KERI's ordinary
rule and the conviction accept it. They are not given to the contract, which reads no registry's rule
before #573; its pinned rows stay in `CheckpointRivalValidityVectors.lean`. Cryptographic reads are
premises. -/
open CardanoKeri Duplicity CardanoKeri.Checkpoint CardanoKeri.Checkpoint.ConvictionQuorum

namespace BoundedRivalVectors

structure Row where
  name : String
  input : CheckpointConviction.Comparison
  expectedRotationValid : Bool
  expectedConvictionAccepted : Bool
  deriving Lean.ToJson

private def bounded := spent (.joint policy)

private def row (name : String) (version : SignedEvent) (rotation conviction : Bool) : Row :=
  ⟨name, ⟨bounded, version⟩, rotation, conviction⟩

/-- The second version of the examples with other receipts, and nothing else changed. -/
private def receiptsOf (signers : List Nat) : SignedEvent := {rival with receipts := sign rival.event signers}

private def newRoster : SignedEvent :=
  signed {rival.event with cuts := roster, adds := [20, 21, 22], eventDigest := "bounded/new-roster"}
    [11] [20, 21, 22]

/-- The writer handed the roster over to four new witnesses; the second version keeps only one of them. -/
private def handover : SignedEvent :=
  signed { writer.event with
    cuts := roster, adds := [20, 21, 22, 23],
    witnessThreshold := 1, eventDigest := "bounded/handover" } [11] [10, 11, 12, 20]

private def handed : CheckpointConviction.Tip :=
  (EventHistory.rotation history0 handover).datum.tip KeyEncoding.symbolic 1 (.joint policy)

private def currentRoster : SignedEvent :=
  signed { writer.event with
    cuts := roster, adds := [20],
    witnessThreshold := 1, eventDigest := "bounded/current-roster" } [11] [20, 21, 22]

def rows : List Row :=
  [row "minimum-exactly" rival true true,
   row "one-receipt-fewer" (receiptsOf [12, 13]) true false,
   row "a-repeated-receipt" (receiptsOf [12, 13, 13]) true false,
   row "receipts-of-the-new-roster-only" newRoster true false,
   ⟨"receipts-of-the-current-roster-only", ⟨handed, currentRoster⟩, true, false⟩,
   row "every-earlier-witness-cut" attack true false,
   row "receipts-over-the-other-branch" {attack with receipts := writer.receipts} true false,
   ⟨"every-earlier-witness-cut-without-a-bound", ⟨spent .abandoned, attack⟩, true, true⟩]

def rotationValid (r : Row) : Bool :=
  (r.input.tip.previous.map fun prior => Duplicity.rotationValid prior r.input.rival).getD false

def convictionAccepted (r : Row) : Bool := r.input.acceptsAt r.input.tip.epoch r.input.tip.sn

#guard rows.length == 8
#guard rows.all fun r => rotationValid r == r.expectedRotationValid
#guard rows.all fun r => convictionAccepted r == r.expectedConvictionAccepted

end BoundedRivalVectors

def main : IO Unit :=
  open BoundedRivalVectors in
  IO.println (Lean.Json.arr (rows.toArray.map Lean.toJson)).compress
