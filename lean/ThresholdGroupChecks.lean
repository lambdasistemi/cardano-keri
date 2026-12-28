import CardanoKeri.DuplicityExamples

/-! Verdicts of the rotation rule over weighted thresholds with nested groups, computed from the model's
own definitions: `Threshold.satisfied`, `Threshold.admitted`, `Threshold.fitsNextKeys`,
`Threshold.weightsAtMostOne`, `Threshold.positiveDenominators`, `Threshold.width` and
`Duplicity.rotationValid` through `CheckpointConviction.accepts`. Nothing here restates a verdict: every
expected value of the export is computed. The rows of the four `DuplicityExamples` theorems about groups are
tagged with their theorem and conjunct, and a guard ties each tagged verdict to the order of the conjuncts of
the theorem. -/
open CardanoKeri Duplicity

namespace ThresholdGroupChecks

private def k (n d : Nat) : Weight := .key ⟨n, d⟩
private def g (n d : Nat) (members : List (Nat × Nat)) : Weight :=
  .group ⟨n, d⟩ (members.map fun (a, b) => ⟨a, b⟩)
private def w (clauses : List (List Weight)) : Threshold := .weighted clauses

/-- The thresholds the rows range over. Each is satisfied, admitted, bounded and fitted at every key count
from one below its width to one above. -/
def thresholds : List (String × Threshold) :=
  [("nested-two-of-three-and-key", w [[g 1 2 [(1,2),(1,2),(1,2)], k 1 2]]),
   ("unearnable-group-beside-key", w [[g 1 1 [(1,2)], k 1 1]]),
   ("earnable-group-beside-key", w [[g 1 1 [(1,2),(1,2)], k 1 1]]),
   ("outer-quarter-alone", w [[g 1 4 [(1,1)]]]),
   ("outer-one-alone", w [[g 1 1 [(1,1)]]]),
   ("admitted-half-group-and-key", w [[g 1 2 [(1,2),(1,2)], k 1 2]]),
   ("key-clause-then-group-clause", w [[k 1 1], [g 1 1 [(1,2),(1,2)]]]),
   ("group-of-two-halves", w [[g 1 1 [(1,2),(1,2)]]]),
   ("group-with-zero-member", w [[g 1 1 [(1,1),(0,1)]]]),
   ("group-without-member", w [[g 1 1 [], k 1 1]]),
   ("member-over-one", w [[g 1 1 [(3,2),(1,2)]]]),
   ("outer-over-one", w [[g 3 2 [(1,2),(1,2)]]]),
   ("member-zero-denominator", w [[g 1 1 [(1,0),(1,2)]]]),
   ("outer-zero-denominator", w [[g 1 0 [(1,1)], k 1 1]]),
   ("no-clause", w []),
   ("key-then-group", w [[k 1 2, g 1 2 [(1,2),(1,2)]]]),
   ("two-groups-each-half", w [[g 1 2 [(1,1)], g 1 2 [(1,2),(1,2)]]]),
   ("two-independent-groups", w [[g 1 2 [(1,1)], g 1 2 [(1,1)]]]),
   ("zero-outer-group-and-key", w [[g 0 1 [(1,1)], k 1 1]]),
   ("unreduced-fractions", w [[g 2 2 [(2,4),(2,4)]]]),
   ("thirds-reach-one", w [[g 1 1 [(1,3),(1,3),(1,3)]]]),
   ("thirds-fall-short", w [[g 1 1 [(1,3),(1,3)]]]),
   ("flat-halves", w [[k 1 2, k 1 2]]),
   ("count-two", .count 2)]

private def signedMask (keys : List Nat) (mask : Nat) : List Nat := keys.filter fun key => mask.testBit key

structure FitRow where
  keyCount : Nat
  fits : Bool
  deriving Lean.ToJson

structure SignRow where
  keyCount : Nat
  signers : List Nat
  satisfied : Bool
  deriving Lean.ToJson

structure ThresholdRows where
  name : String
  threshold : Threshold
  width : Nat
  admitted : Bool
  weightsAtMostOne : Bool
  positiveDenominators : Bool
  fits : List FitRow
  satisfied : List SignRow
  deriving Lean.ToJson

private def rowsOf (name : String) (t : Threshold) : ThresholdRows :=
  let width := t.width
  let fitCounts := (List.range 3).map (· + (width - 1)) |>.eraseDups
  let masked := (List.range (2 ^ width)).map fun mask =>
    SignRow.mk width (signedMask (List.range width) mask)
      (t.satisfied (List.range width) (signedMask (List.range width) mask))
  let off := [width + 1, width - 1].filter (· ≥ 1) |>.map fun n =>
    SignRow.mk n (List.range n) (t.satisfied (List.range n) (List.range n))
  ⟨name, t, width, t.admitted, t.weightsAtMostOne, t.positiveDenominators,
    fitCounts.map fun n => FitRow.mk n (t.fitsNextKeys n), masked ++ off⟩

def thresholdRows : List ThresholdRows := thresholds.map fun (n, t) => rowsOf n t

structure ExampleRow where
  theorem_ : String
  conjunct : Nat
  /-- "satisfied", "admitted" or "fits" -/
  check : String
  threshold : Threshold
  /-- the identities of the keys, in order -/
  keys : List Nat
  keyCount : Nat
  /-- the identities of the signing keys -/
  signers : List Nat
  expected : Bool
  deriving Lean.ToJson

private def satisfiedRow (name : String) (i : Nat) (t : Threshold) (keys signers : List Nat) : ExampleRow :=
  ⟨name, i, "satisfied", t, keys, keys.length, signers, t.satisfied keys signers⟩

private def admittedRow (name : String) (i : Nat) (t : Threshold) : ExampleRow :=
  ⟨name, i, "admitted", t, [], t.width, [], t.admitted⟩

private def fitsRow (name : String) (i : Nat) (t : Threshold) (n : Nat) : ExampleRow :=
  ⟨name, i, "fits", t, [], n, [], t.fitsNextKeys n⟩

private def nested := w [[g 1 2 [(1,2),(1,2),(1,2)], k 1 2]]
private def unearnable := w [[g 1 1 [(1,2)], k 1 1]]
private def earnable := w [[g 1 1 [(1,2),(1,2)], k 1 1]]
private def quarter := w [[g 1 4 [(1,1)]]]
private def halves := w [[g 1 2 [(1,2),(1,2)], k 1 2]]

/-- The conjuncts of the four `DuplicityExamples` theorems about groups, in their order. -/
def examples : List ExampleRow :=
  [satisfiedRow "nested_weight_requires_inner_threshold" 1 nested [1,2,3,4] [1,2,4],
   satisfiedRow "nested_weight_requires_inner_threshold" 2 nested [1,2,3,4] [1,4],
   satisfiedRow "unearnable_group_refused_beside_a_sufficient_key" 1 unearnable [1,2] [2],
   satisfiedRow "unearnable_group_refused_beside_a_sufficient_key" 2 earnable [1,2,3] [3],
   admittedRow "admission_is_separate_from_authorization" 1 unearnable,
   satisfiedRow "admission_is_separate_from_authorization" 2 unearnable [1,2] [1,2],
   admittedRow "admission_is_separate_from_authorization" 3 quarter,
   satisfiedRow "admission_is_separate_from_authorization" 4 quarter [1] [1],
   admittedRow "admission_is_separate_from_authorization" 5 halves,
   satisfiedRow "admission_is_separate_from_authorization" 6 halves [1,2,3] [3],
   satisfiedRow "admission_is_separate_from_authorization" 7 halves [1,2,3] [1,2,3],
   fitsRow "unearnable_group_refused_in_the_next_rule" 1 unearnable 2,
   fitsRow "unearnable_group_refused_in_the_next_rule" 2 earnable 3]

private def verdicts (name : String) : List Bool :=
  (examples.filter (·.theorem_ == name)).map (·.expected)

-- each theorem's conjuncts, true or false in order, are the verdicts the rows carry
#guard verdicts "nested_weight_requires_inner_threshold" == [true, false]
#guard verdicts "unearnable_group_refused_beside_a_sufficient_key" == [false, true]
#guard verdicts "admission_is_separate_from_authorization" == [false, false, false, false, true, false, true]
#guard verdicts "unearnable_group_refused_in_the_next_rule" == [false, true]
#guard (examples.filter fun r => r.theorem_ == "admission_is_separate_from_authorization").map (·.conjunct) == [1,2,3,4,5,6,7]

/-- The pinned rows are read by the contract's generated tests, and the contract reads no registry's
rule before #573, so the tip is printed without it. Every tip here is of a registry without a bound. -/
local instance : Lean.ToJson CheckpointConviction.Tip := ⟨fun t =>
  Lean.Json.mkObj [("aid", Lean.toJson t.aid), ("epoch", Lean.toJson t.epoch), ("sn", Lean.toJson t.sn),
    ("keys", Lean.toJson t.keys), ("previous", Lean.toJson t.previous), ("writer", Lean.toJson t.writer)]⟩

/-- A rotation judged against the commitments of its predecessor, with the checkpoint's writer a different
event at the same sequence. -/
structure RotationRow where
  name : String
  prior : Predecessor
  rotation : SignedEvent
  expected : Bool
  accepted : Bool
  tip : CheckpointConviction.Tip
  deriving Lean.ToJson

private def writerOf (aid : Nat) : Content :=
  ⟨aid, 1, .rotation, 0, [], .count 1, [], .count 1, [], [], 0, [], "first-seen"⟩

private def rotationRow (name : String) (aid : Nat)
    (priorKeys : List Nat) (priorNext : Threshold) (keys : List Nat) (current : Threshold)
    (nextKeys : List Nat) (next : Threshold) (signers : List Nat) : RotationRow :=
  let prior : Predecessor := ⟨aid, 0, false, priorKeys, priorNext, []⟩
  let body : Content := ⟨aid, 1, .rotation, aid + 1, keys, current, nextKeys, next, [], [], 0, [], name⟩
  let rival := signed body signers []
  let tip : CheckpointConviction.Tip :=
    ⟨aid, 1, 1, ⟨[], .count 1, [], .count 1, [], 0⟩, some prior, writerOf aid, .abandoned⟩
  ⟨name, prior, rival, rotationValid prior rival, CheckpointConviction.accepts tip rival, tip⟩

private def one := Threshold.count 1
private def unearnableOver2 := unearnable
private def earnableOver3 := earnable

/-- Group rules in the rival's current rule, the previous next rule and the rival's own next rule, each next to
a control that differs in the one condition. -/
def rotations : List RotationRow :=
  [rotationRow "group earnable both rules, key alone" 301 [1,2,3] earnableOver3 [1,2,3] earnableOver3 [4,5,6] earnableOver3 [3],
   rotationRow "group earnable both rules, group and key" 303 [1,2,3] earnableOver3 [1,2,3] earnableOver3 [4,5,6] earnableOver3 [1,2,3],
   rotationRow "group earnable both rules, group members only" 305 [1,2,3] earnableOver3 [1,2,3] earnableOver3 [4,5,6] earnableOver3 [1,2],
   rotationRow "unearnable group in the rival's rule beside a sufficient key" 307 [1,2] one [1,2] unearnableOver2 [4,5,6] earnableOver3 [2],
   rotationRow "unearnable group in the rival's rule, every key signing" 309 [1,2] one [1,2] unearnableOver2 [4,5,6] earnableOver3 [1,2],
   rotationRow "unearnable group in the previous next rule beside a sufficient key" 311 [1,2] unearnableOver2 [1,2] one [4,5,6] earnableOver3 [2],
   rotationRow "unearnable group in the previous next rule, every key signing" 313 [1,2] unearnableOver2 [1,2] one [4,5,6] earnableOver3 [1,2],
   rotationRow "outer weights of the rival's rule total a quarter" 315 [1] one [1] quarter [4] one [1],
   rotationRow "outer weights of the previous next rule total a quarter" 317 [1] quarter [1] one [4] one [1],
   rotationRow "outer weights of the rival's next rule total a quarter" 319 [1] one [1] one [4] quarter [1],
   rotationRow "outer weight one alone in the rival's rule" 321 [1] one [1] (w [[g 1 1 [(1,1)]]]) [4] one [1],
   rotationRow "next rule width counts the group members, fitting" 323 [1,2] one [1,2] one [4,5,6] earnableOver3 [1,2],
   rotationRow "next rule width counts the group members, one key short" 325 [1,2] one [1,2] one [4,5] earnableOver3 [1,2],
   rotationRow "next rule width counts the group members, no key" 327 [1,2] one [1,2] one [] earnableOver3 [1,2],
   rotationRow "next rule with an unearnable group, keys to spare" 329 [1,2] one [1,2] one [4,5,6,7] unearnableOver2 [1,2],
   rotationRow "member over one in the rival's rule" 331 [1,2] one [1,2] (w [[g 1 1 [(3,2),(1,2)]]]) [4] one [1,2],
   rotationRow "member over one in the previous next rule" 333 [1,2] (w [[g 1 1 [(3,2),(1,2)]]]) [1,2] one [4] one [1,2],
   rotationRow "member over one in the rival's next rule" 335 [1,2] one [1,2] one [4,5] (w [[g 1 1 [(3,2),(1,2)]]]) [1,2],
   rotationRow "outer over one in the rival's rule" 337 [1,2] one [1,2] (w [[g 3 2 [(1,2),(1,2)]]]) [4] one [1,2],
   rotationRow "outer over one in the previous next rule" 339 [1,2] (w [[g 3 2 [(1,2),(1,2)]]]) [1,2] one [4] one [1,2],
   rotationRow "outer over one in the rival's next rule" 341 [1,2] one [1,2] one [4,5] (w [[g 3 2 [(1,2),(1,2)]]]) [1,2],
   rotationRow "member with a zero denominator in the rival's next rule" 343 [1,2] one [1,2] one [4,5] (w [[g 1 1 [(1,0),(1,2)]]]) [1,2],
   rotationRow "member with a zero denominator in the rival's rule" 345 [1,2] one [1,2] (w [[g 1 1 [(1,0),(1,2)]]]) [4] one [1,2],
   rotationRow "rule narrower than the keys" 347 [1,2,3] one [1,2,3] (w [[g 1 1 [(1,2),(1,2)]]]) [4] one [1,2,3],
   rotationRow "rule wider than the keys" 349 [1,2] one [1,2] earnableOver3 [4] one [1,2],
   rotationRow "group in a second clause, all signing" 351 [1,2,3] one [1,2,3] (w [[k 1 1], [g 1 1 [(1,2),(1,2)]]]) [4] one [1,2,3],
   rotationRow "group in a second clause, one member missing" 353 [1,2,3] one [1,2,3] (w [[k 1 1], [g 1 1 [(1,2),(1,2)]]]) [4] one [1,2],
   rotationRow "previous next rule of two groups, both exposed" 355 [1,2] (w [[g 1 2 [(1,1)], g 1 2 [(1,1)]]]) [1,2] one [4] one [1,2],
   rotationRow "previous next rule of two groups, one key not carried over" 357 [1,2] (w [[g 1 2 [(1,1)], g 1 2 [(1,1)]]]) [1,3] one [4] one [1,3],
   rotationRow "rule of unreduced fractions" 359 [1,2] one [1,2] (w [[g 2 2 [(2,4),(2,4)]]]) [4] one [1,2],
   rotationRow "rival's rule over thirds, all signing" 361 [1,2,3] one [1,2,3] (w [[g 1 1 [(1,3),(1,3),(1,3)]]]) [4] one [1,2,3],
   rotationRow "rival's rule over thirds, one missing" 363 [1,2,3] one [1,2,3] (w [[g 1 1 [(1,3),(1,3),(1,3)]]]) [4] one [1,2],
   rotationRow "group rule in all three places" 365 [1,2,3] earnableOver3 [1,2,3] earnableOver3 [4,5,6] earnableOver3 [1,2,3],
   rotationRow "no clause in the rival's rule" 367 [1,2] one [1,2] (w []) [4] one [1,2]]

-- the controls: a verdict of each polarity is present for each place a group rule sits
#guard rotations.any (·.expected) && rotations.any (!·.expected)
#guard rotations.all fun r => r.accepted == r.expected

end ThresholdGroupChecks

def main : IO Unit := IO.println (Lean.Json.mkObj [
  ("thresholds", Lean.toJson ThresholdGroupChecks.thresholdRows),
  ("examples", Lean.toJson ThresholdGroupChecks.examples),
  ("rotations", Lean.toJson ThresholdGroupChecks.rotations)]).compress
