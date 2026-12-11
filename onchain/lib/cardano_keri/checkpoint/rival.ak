//// The conviction predicate of the checkpoint spend: a rival rotation is
//// judged against the commitments of the event before the one that wrote the
//// checkpoint, under the rival's own thresholds and derived witnesses (Lean
//// `Duplicity.rotationValid`, `CheckpointConviction.accepts`).

use aiken/collection/list
use cardano_keri/checkpoint/message.{next_key_digest}
use cardano_keri/checkpoint/threshold.{
  Fraction, Group, Threshold, Unweighted, Weight, Weighted, evaluate,
}

/// What the previous establishment committed to (Lean `Predecessor`). The
/// profile is non-delegated, so the delegated flag is not carried.
pub type Previous {
  aid: ByteArray,
  sn: Int,
  next_keys: List<ByteArray>,
  next_threshold: Threshold,
  witnesses: List<ByteArray>,
}

/// A rival rotation as decoded, with the signatures and receipts that
/// verified over its own signed bytes (Lean `SignedEvent` after the primitive
/// verifications). `event_digest` is the event's own digest.
pub type Rotation {
  aid: ByteArray,
  sn: Int,
  is_rotation: Bool,
  structure_ok: Bool,
  keys: List<ByteArray>,
  /// How many next-key commitments the rotation declares (its `n`).
  next_key_count: Int,
  threshold: Threshold,
  next_threshold: Threshold,
  cuts: List<ByteArray>,
  adds: List<ByteArray>,
  toad: Int,
  signers: List<ByteArray>,
  receipts: List<ByteArray>,
  event_digest: ByteArray,
}

/// The spent checkpoint's side of a conviction (Lean `Tip`, without the key
/// material whose agreement with the datum is a separate check).
pub type Tip {
  aid: ByteArray,
  epoch: Int,
  sn: Int,
  previous: Option<Previous>,
  writer_digest: ByteArray,
}

// ---------------------------------------------------------
// Thresholds
// ---------------------------------------------------------

/// The fractions a weight carries: its own, or a group's outer one and then its members'.
fn fractions(weight: Weight) -> List<Fraction> {
  when weight is {
    Weight { num, den } -> [Fraction { num, den }]
    Group { outer, members } -> [outer, ..members]
  }
}

/// The weight a clause counts at the top level (Lean `Weight.outer`): a key's own, a group's outer one.
fn outer_of(weight: Weight) -> Fraction {
  when weight is {
    Weight { num, den } -> Fraction { num, den }
    Group { outer, .. } -> outer
  }
}

/// The key positions a weight consumes (Lean `Weight.width`): one for a key, one per member of a group.
fn weight_width(weight: Weight) -> Int {
  when weight is {
    Weight { .. } -> 1
    Group { members, .. } -> list.length(members)
  }
}

/// The key positions the clauses consume (Lean `Threshold.width` of a weighted rule).
fn width(clauses: List<List<Weight>>) -> Int {
  list.foldl(
    clauses,
    0,
    fn(clause, total) {
      list.foldl(clause, total, fn(weight, sum) { sum + weight_width(weight) })
    },
  )
}

/// Whether the fractions total at least one, exactly (Lean `sumAtLeastOne`: `Fraction.add` from zero, then
/// `Fraction.atLeastOne`).
fn sum_at_least_one(fractions: List<Fraction>) -> Bool {
  let (num, den) = list.foldl(
    fractions,
    (0, 1),
    fn(f, total) {
      let (n, d) = total
      (n * f.den + f.num * d, d * f.den)
    },
  )
  den > 0 && num >= den
}

/// A group can earn its outer weight only when its members total at least one; a key always can (Lean
/// `Weight.earnable`).
fn earnable(weight: Weight) -> Bool {
  when weight is {
    Weight { .. } -> True
    Group { members, .. } -> sum_at_least_one(members)
  }
}

/// The admission of one clause, which no signer touches (Lean `clauseAdmitted`): every group of it can earn its outer
/// weight, then the clause's top-level weights, a group counted by its outer weight, total at least one. A clause with
/// no weight, a group with no member and a fraction with a zero denominator fail one of these two totals, so Lean's
/// separate `Weight.wellFormed` and non-empty tests add nothing here.
fn clause_admitted(clause: List<Weight>) -> Bool {
  list.all(clause, earnable) && sum_at_least_one(list.map(clause, outer_of))
}

/// A weighted rule is admitted when it has a clause and each clause is admitted; a count is admitted here (its range
/// is tested against the keys where it is satisfied). Lean `Threshold.admitted`.
pub fn admitted(threshold: Threshold) -> Bool {
  when threshold is {
    Unweighted(_) -> True
    Weighted(clauses) ->
      !list.is_empty(clauses) && list.all(clauses, clause_admitted)
  }
}

/// Every individual weight at most one, a group's outer weight and each of its members alike (the keripy ceiling, Lean
/// `Threshold.weightsAtMostOne`). A count has no weights.
pub fn weights_at_most_one(threshold: Threshold) -> Bool {
  when threshold is {
    Unweighted(_) -> True
    Weighted(clauses) ->
      list.all(
        clauses,
        fn(clause) {
          list.all(
            clause,
            fn(weight) { list.all(fractions(weight), fn(f) { f.num <= f.den }) },
          )
        },
      )
  }
}

/// Every denominator of a declared rule positive, a group's outer weight and each of its members alike (Lean
/// `Threshold.positiveDenominators`).
pub fn positive_denominators(threshold: Threshold) -> Bool {
  when threshold is {
    Unweighted(_) -> True
    Weighted(clauses) ->
      list.all(
        clauses,
        fn(clause) {
          list.all(
            clause,
            fn(weight) { list.all(fractions(weight), fn(f) { f.den > 0 }) },
          )
        },
      )
  }
}

/// Every numerator of a rule a natural number. The model's `Fraction` fields are `Nat`, so a negative one has no
/// model state and is refused where the decoded rule enters `rotation_valid`; this is a representation boundary below
/// the model (Aiken's `Int` can be negative), not a row of the model. Without it a group with signed members -1/2, 1
/// and 1/2 passes the ceiling, the denominators, earnability and the signed total. A negative denominator is refused
/// by `positive_denominators` and by `evaluate`.
pub fn numerators_are_natural(threshold: Threshold) -> Bool {
  when threshold is {
    Unweighted(_) -> True
    Weighted(clauses) ->
      list.all(
        clauses,
        fn(clause) {
          list.all(
            clause,
            fn(weight) { list.all(fractions(weight), fn(f) { f.num >= 0 }) },
          )
        },
      )
  }
}

/// Lean `Threshold.satisfied`: the rule is admitted and `evaluate` finds its signers authorizing it. `evaluate` is
/// the model's authorization: a count of at least one and at most the key count is met by that many distinct signing
/// positions (a count of zero never is); a weighted rule needs clauses that partition exactly the keys, each clause's
/// signed contributions totalling at least one, a group counted by its outer weight once its signed members total one.
/// `evaluate` alone is not enough: it does not refuse a rule whose group cannot earn its outer weight.
pub fn satisfied(
  threshold: Threshold,
  key_count: Int,
  signed: List<Int>,
) -> Bool {
  admitted(threshold) && evaluate(threshold, key_count, signed)
}

/// A declared next rule fits the next keys it declares (Lean `Threshold.fitsNextKeys`): its width, a group counting
/// its members, is at most the key count, and a weighted rule is admitted. A count of zero over no keys (abandonment)
/// fits.
pub fn fits_next_keys(threshold: Threshold, key_count: Int) -> Bool {
  when threshold is {
    Unweighted(m) -> m >= 0 && m <= key_count
    Weighted(clauses) -> width(clauses) <= key_count && admitted(threshold)
  }
}

// ---------------------------------------------------------
// The rival's own rules
// ---------------------------------------------------------

fn distinct(xs: List<ByteArray>) -> Bool {
  list.length(list.unique(xs)) == list.length(xs)
}

/// The positions of `keys` that satisfy `signed`.
fn positions_where(
  keys: List<ByteArray>,
  signed: fn(ByteArray) -> Bool,
) -> List<Int> {
  list.indexed_foldr(
    keys,
    [],
    fn(i, key, positions) {
      if signed(key) {
        [i, ..positions]
      } else {
        positions
      }
    },
  )
}

/// The witnesses the rival establishes: the previous ones without its cuts,
/// then its additions not already present, in order (Lean `derivedWitnesses`).
pub fn derived_witnesses(previous: Previous, rival: Rotation) -> List<ByteArray> {
  let kept = list.filter(previous.witnesses, fn(w) { !list.has(rival.cuts, w) })
  list.foldl(
    rival.adds,
    kept,
    fn(add, witnesses) {
      if list.has(witnesses, add) {
        witnesses
      } else {
        list.concat(witnesses, [add])
      }
    },
  )
}

/// The previous next threshold is met by the rival's signed keys it committed
/// to, and the rival's own threshold by its own keys (Lean `signingValid`).
fn signing_valid(previous: Previous, rival: Rotation) -> Bool {
  and {
    !list.is_empty(previous.next_keys),
    distinct(previous.next_keys),
    distinct(rival.keys),
    !list.is_empty(rival.keys),
    satisfied(
      rival.threshold,
      list.length(rival.keys),
      positions_where(rival.keys, fn(key) { list.has(rival.signers, key) }),
    ),
    {
      let committed = list.map(
        list.filter(rival.keys, fn(key) { list.has(rival.signers, key) }),
        next_key_digest,
      )
      satisfied(
        previous.next_threshold,
        list.length(previous.next_keys),
        positions_where(
          previous.next_keys,
          fn(commitment) { list.has(committed, commitment) },
        ),
      )
    },
  }
}

/// The rival's receipts come from the witnesses it derives, and reach its own
/// receipt threshold (Lean `receiptsValid`).
fn receipts_valid(previous: Previous, rival: Rotation) -> Bool {
  let witnesses = derived_witnesses(previous, rival)
  let receipted = list.filter(witnesses, fn(w) { list.has(rival.receipts, w) })
  and {
    distinct(previous.witnesses),
    distinct(rival.cuts),
    distinct(rival.adds),
    // witness changes (#598): a cut is a member of the previous set, an addition
    // is not, and a nonempty resulting set needs a positive receipt threshold
    list.all(rival.cuts, fn(w) { list.has(previous.witnesses, w) }),
    list.all(rival.adds, fn(w) { !list.has(previous.witnesses, w) }),
    list.is_empty(witnesses) || rival.toad > 0,
    rival.toad >= 0,
    rival.toad <= list.length(witnesses),
    rival.toad <= list.length(receipted),
  }
}

/// A rival is a valid rotation against the previous commitments (Lean
/// `Duplicity.rotationValid`): a structurally verified rotation of the same
/// identifier at a later sequence, admitted as keripy admits it, signed and
/// receipted under its own rules.
pub fn rotation_valid(previous: Previous, rival: Rotation) -> Bool {
  and {
    rival.is_rotation,
    rival.structure_ok,
    fits_next_keys(rival.next_threshold, rival.next_key_count),
    numerators_are_natural(previous.next_threshold),
    numerators_are_natural(rival.threshold),
    numerators_are_natural(rival.next_threshold),
    weights_at_most_one(previous.next_threshold),
    weights_at_most_one(rival.threshold),
    weights_at_most_one(rival.next_threshold),
    positive_denominators(rival.next_threshold),
    rival.aid == previous.aid,
    previous.sn < rival.sn,
    receipts_valid(previous, rival),
    signing_valid(previous, rival),
  }
}

/// The conviction predicate of the checkpoint spend (Lean
/// `CheckpointConviction.accepts`): the checkpoint has rotated and carries its
/// previous commitments, the rival is for the same identifier and position,
/// is a valid rotation against those commitments, and has an event digest
/// other than the writer's.
pub fn conviction_accepts(tip: Tip, rival: Rotation) -> Bool {
  when tip.previous is {
    None -> False
    Some(previous) -> and {
        tip.epoch != 0,
        tip.aid == rival.aid,
        tip.sn == rival.sn,
        tip.writer_digest != rival.event_digest,
        rotation_valid(previous, rival),
      }
  }
}
