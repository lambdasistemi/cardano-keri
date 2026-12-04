import CardanoKeri.JointWitnessRotation

/-! Export ordinary and protected decisions over the same signed histories.
Receipt identifiers name fixture witness keys. -/
open Lean CardanoKeri CardanoKeri.Checkpoint CardanoKeri.Duplicity CardanoKeri.JointWitnessRotation

namespace JointWitnessVectors

def old := [10, 11, 12, 13, 14]
def replacement := [20, 21, 22]

def inception : Content :=
  ⟨1, 0, .inception, 0, [1], .count 1, [1], .count 1, [], [], 5, [], "inception"⟩

def signed (e : Content) (signers : List Nat) : SignedEvent :=
  ⟨e, true, [⟨1, e, true⟩], signers.map fun w => ⟨w, e, true⟩⟩

def start := EventHistory.inception (signed inception old) old

def rotate (prev : EventHistory) (cuts adds : List Nat) (digest : String) : Content :=
  { inception with
    sn := prev.writer.event.sn + 1
    kind := .rotation
    cuts := cuts
    adds := adds
    witnessThreshold := 1
    eventDigest := digest }

def first := rotate start old replacement "replacement"
def lower := rotate start [] [] "threshold"
def full := EventHistory.rotation start (signed first [10,11,12,13,20])
def gap := EventHistory.rotation start (signed first [20])
def second := rotate full [] [] "second"

def row (label : String) (f : Nat) (prior : EventHistory) (event : Content)
    (signers : List Nat) (otherReceipts : List Signature := []) : Json :=
  let registry : Registry := ⟨7, ⟨f⟩⟩
  let candidate := { signed event signers with receipts := (signed event signers).receipts ++ otherReceipts }
  Json.mkObj [("name", toJson label), ("faultBound", toJson f),
    ("prior", toJson prior), ("event", toJson candidate),
    ("ordinary", toJson (rotationValid prior.predecessor candidate)),
    ("advance", toJson (accepts registry.policy prior.predecessor candidate)),
    ("replay", toJson (replay registry 1 (.rotation prior candidate)).isSome)]

def rows := [
  row "complete-replacement" 1 start first [10,11,12,13,20],
  row "other-event-outgoing" 1 start first [20] (signed lower [10,11,12,13]).receipts,
  row "incoming-only" 1 start first [20],
  row "outgoing-only" 1 start first [10,11,12,13],
  row "duplicate-outgoing" 1 start first [10,10,11,12,20],
  row "threshold-only-one" 1 start lower [10],
  row "threshold-only-four" 1 start lower [10,11,12,13],
  row "three-old-at-zero" 0 start first [10,11,12,20],
  row "three-old-at-one" 1 start first [10,11,12,20],
  row "second-with-three" 1 full second [20,21,22],
  row "second-with-two" 1 full second [20,21],
  row "missing-prefix" 1 gap second [20,21,22]]

def inceptionRow (name : String) (roster : List Nat) (tally : Nat) (signers : List Nat) : Json :=
  let event := signed { inception with witnessThreshold := tally } signers
  Json.mkObj [("name", toJson name), ("roster", toJson roster), ("event", toJson event),
    ("enroll", toJson (witnessedInception 1 event roster))]

def inceptions := [
  inceptionRow "tally-one" old 1 [10], inceptionRow "tally-size" old 5 old,
  inceptionRow "zero-roster" [] 0 [], inceptionRow "zero-tally" old 0 [],
  inceptionRow "oversized-tally" old 6 old, inceptionRow "missing-receipts" old 5 [10]]

end JointWitnessVectors

def main : IO Unit := IO.println (Json.mkObj [("rotations", toJson JointWitnessVectors.rows),
  ("inceptions", toJson JointWitnessVectors.inceptions)]).compress
