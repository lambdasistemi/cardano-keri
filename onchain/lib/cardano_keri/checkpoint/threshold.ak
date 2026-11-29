//// Frozen KERI `kt`/`nt` threshold wire codec (F18), #68 Slice 5.
////
//// Mirrors the Slice-2 Haskell `Cardano.KERI.AID.Checkpoint.Threshold`
//// byte-for-byte: the `Threshold` sum (constructor 0 = `Unweighted`,
//// constructor 1 = `Weighted`) and the `Weight` record (constructor 0,
//// fields `num`/`den`) encode to the exact canonical Plutus-Data CBOR the
//// Haskell encoder emits (see `vectors.ak`). Constructor indices and field
//// order are protocol surface: they change only by minting a new version tag.
////
//// This is a validator-free schema-support layer: the frozen types, the F18
//// well-formedness predicate (rules 1-13), and a deterministic `evaluate`
//// using exact rational (cross-multiplied) arithmetic — no floats, no rounding.

use aiken/collection/list
use aiken/math
use aiken/primitive/bytearray

// ---------------------------------------------------------
// Types (constructor order frozen — confirmed against vectors.ak)
// ---------------------------------------------------------

/// An exact rational weight `num/den` in reduced canonical form
/// (`den > 0`, `num >= 0`, `num <= den`, `gcd(num, den) == 1`). Zero weights
/// are legal KERI (the reserve/custodial-rotation pattern); the gcd rule
/// makes `0/1` the unique canonical zero spelling.
/// Encodes as `Constr 0 [I num, I den]`.
///
/// A weight is a single key's (constructor 0, as it has always been encoded) or a group's (constructor 1): a group
/// consumes one key position per member in list order, and contributes its outer fraction once, when the weights of its
/// signed members sum to at least one. A member is a fraction, so nesting ends at that level.
pub type Weight {
  Weight { num: Int, den: Int }
  Group { outer: Fraction, members: List<Fraction> }
}

/// A fraction of a group: its outer weight or one of its members. Encodes as `Constr 0 [I num, I den]`, as a flat weight.
pub type Fraction {
  num: Int,
  den: Int,
}

/// A KERI signing threshold (`kt`/`nt`): either an integer `m`-of-`n` or a
/// fractionally weighted multi-clause threshold. Clauses partition the key
/// list positionally and are logically ANDed.
pub type Threshold {
  /// Integer `m`-of-`n` (Constr 0). All keys carry implicit weight 1.
  Unweighted(Int)
  /// Fractionally weighted; clauses partition `cur_keys` positionally (Constr 1).
  Weighted(List<List<Weight>>)
}

/// A specific F18 well-formedness rejection reason (mirrors the Slice-2
/// `ThresholdError`).
pub type ThresholdError {
  /// Rule 1: empty key set.
  EmptyKeys
  /// Rule 2: duplicate `KeyDigest`.
  DuplicateKey
  /// Rule 3: a key digest is not exactly 32 bytes.
  KeyWidth
  /// Rule 4: `Unweighted(m)` with `m < 1` or `m > n`.
  UnweightedRange
  /// Rule 5: empty clause set or an empty clause.
  EmptyClause
  /// Rule 6: clause lengths do not partition the key list.
  PartitionMismatch
  /// Rule 7: a weight has `den <= 0`.
  NonPositiveDen
  /// Rule 8: a weight has `num < 0` (negative weight).
  NegativeNum
  /// Rule 9: a weight has `num > den` (over unity).
  OverUnityWeight
  /// Rule 10: a weight is unreduced (`gcd(num, den) != 1`).
  UnreducedWeight
  /// Rule 11: a weight's denominator exceeds `max_weight_denom`.
  WeightOutOfBound
  /// Rule 12: a clause's weights sum to `< 1` (unsatisfiable).
  UnsatisfiableClause
  /// A declaration of next commitments has more weights than commitments.
  DeclarationWidth
}

/// The result of the F18 well-formedness check. Aiken's prelude has no
/// `Result`, so this custom sum mirrors the Slice-2 Haskell
/// `Either ThresholdError ()`: `Valid` ≙ `Right ()`, `Invalid(e)` ≙ `Left e`.
pub type Verdict {
  Valid
  Invalid(ThresholdError)
}

/// Frozen V1 upper bound on a `Weight` denominator: `2^32 = 4294967296`
/// (F18 rule 11). Changing it requires a new version tag.
pub const max_weight_denom: Int = 4294967296

// ---------------------------------------------------------
// F18 well-formedness (rules 1-13)
// ---------------------------------------------------------

/// The F18 well-formedness predicate over a positional `(keys, threshold)`
/// pair. Total and deterministic; each rejection maps to a specific
/// `ThresholdError`. Rule 13 (nesting ends at one level) is enforced
/// structurally by the typed `Weight`: a group's members are fractions, and a
/// deeper `Data` shape fails the soft-cast to `Threshold`.
pub fn well_formed(keys: List<ByteArray>, threshold: Threshold) -> Verdict {
  if list.is_empty(keys) {
    // Rule 1.
    Invalid(EmptyKeys)
  } else if !list.all(keys, fn(k) { bytearray.length(k) == 32 }) {
    // Rule 3.
    Invalid(KeyWidth)
  } else if list.length(list.unique(keys)) != list.length(keys) {
    // Rule 2.
    Invalid(DuplicateKey)
  } else {
    when threshold is {
      Unweighted(m) ->
        // Rule 4: 1 <= m <= n.
        if 1 <= m && m <= list.length(keys) {
          Valid
        } else {
          Invalid(UnweightedRange)
        }
      Weighted(clauses) -> well_formed_weighted(keys, clauses)
    }
  }
}

/// The declaration of next commitments an inception makes: the commitments are non-empty, 32 bytes each and distinct,
/// and the threshold is a numeric one within them or weighted clauses that are each non-empty, whose weights number at
/// most the commitments (the clauses need not partition them), whose individual weights have a positive denominator
/// within the bound and lie between zero and one, in any spelling (an unreduced weight is admitted), and whose every
/// clause totals at least one. Nothing here says which later rotation satisfies it. The declaration of an inception and the one of a rotation (the
/// model's `rotationValid`) are judged alike; the current rule of a key state is checked by `well_formed`.
pub fn next_declaration_well_formed(
  keys: List<ByteArray>,
  threshold: Threshold,
) -> Verdict {
  when threshold is {
    Weighted(clauses) ->
      // the commitments themselves: non-empty, 32 bytes, distinct
      when well_formed(keys, Unweighted(1)) is {
        Invalid(e) -> Invalid(e)
        Valid ->
          if list.is_empty(clauses) || list.any(clauses, list.is_empty) {
            Invalid(EmptyClause)
          } else if sum_lengths(clauses) > list.length(keys) {
            Invalid(DeclarationWidth)
          } else {
            when check_weights(list.flat_map(clauses, fn(c) { c }), False) is {
              Invalid(e) -> Invalid(e)
              Valid -> check_clause_sums(clauses)
            }
          }
      }
    _ -> well_formed(keys, threshold)
  }
}

fn well_formed_weighted(
  keys: List<ByteArray>,
  clauses: List<List<Weight>>,
) -> Verdict {
  if list.is_empty(clauses) || list.any(clauses, list.is_empty) {
    // Rule 5.
    Invalid(EmptyClause)
  } else if sum_lengths(clauses) != list.length(keys) {
    // Rule 6.
    Invalid(PartitionMismatch)
  } else {
    // Rules 7-11 (each weight), then rule 12 (each clause sum).
    when check_weights(list.flat_map(clauses, fn(c) { c }), True) is {
      Invalid(e) -> Invalid(e)
      Valid -> check_clause_sums(clauses)
    }
  }
}

/// The number of key positions the weights of the clauses consume: one per key, one per member of a group.
fn sum_lengths(clauses: List<List<Weight>>) -> Int {
  list.foldl(clauses, 0, fn(c, acc) { acc + clause_width(c) })
}

fn clause_width(ws: List<Weight>) -> Int {
  list.foldl(ws, 0, fn(w, acc) { acc + weight_width(w) })
}

fn weight_width(w: Weight) -> Int {
  when w is {
    Weight { .. } -> 1
    Group { members, .. } -> list.length(members)
  }
}

/// The fractions of a weight: its own, or the outer one and then the members' of a group.
fn weight_fractions(w: Weight) -> List<Fraction> {
  when w is {
    Weight { num, den } -> [Fraction { num, den }]
    Group { outer, members } -> [outer, ..members]
  }
}

fn weight_outer(w: Weight) -> Fraction {
  when w is {
    Weight { num, den } -> Fraction { num, den }
    Group { outer, .. } -> outer
  }
}

/// Each weight; `reduced` also requires lowest terms.
fn check_weights(ws: List<Weight>, reduced: Bool) -> Verdict {
  when ws is {
    [] -> Valid
    [w, ..rest] ->
      when check_weight(w, reduced) is {
        Invalid(e) -> Invalid(e)
        Valid -> check_weights(rest, reduced)
      }
  }
}

// A group has members; each fraction of the weight is checked.
fn check_weight(w: Weight, reduced: Bool) -> Verdict {
  when w is {
    Group { members: [], .. } -> Invalid(EmptyClause)
    _ -> check_fractions(weight_fractions(w), reduced)
  }
}

fn check_fractions(fs: List<Fraction>, reduced: Bool) -> Verdict {
  when fs is {
    [] -> Valid
    [f, ..rest] ->
      when check_fraction(f, reduced) is {
        Invalid(e) -> Invalid(e)
        Valid -> check_fractions(rest, reduced)
      }
  }
}

fn check_fraction(f: Fraction, reduced: Bool) -> Verdict {
  let Fraction { num, den } = f
  if den <= 0 {
    Invalid(NonPositiveDen)
  } else if num < 0 {
    Invalid(NegativeNum)
  } else if num > den {
    Invalid(OverUnityWeight)
  } else if reduced && math.gcd(num, den) != 1 {
    Invalid(UnreducedWeight)
  } else if den > max_weight_denom {
    Invalid(WeightOutOfBound)
  } else {
    Valid
  }
}

fn check_clause_sums(clauses: List<List<Weight>>) -> Verdict {
  when clauses is {
    [] -> Valid
    [c, ..rest] ->
      if clause_sum_ge_one(c) {
        check_clause_sums(rest)
      } else {
        Invalid(UnsatisfiableClause)
      }
  }
}

// sum(the outer weights of the clause) >= 1 and the weights of every group's members sum to >= 1, exact rational via
// cross-multiplication (the model's `fitsNextKeys`).
fn clause_sum_ge_one(ws: List<Weight>) -> Bool {
  sum_ge_one(list.map(ws, weight_outer)) && list.all(
    ws,
    fn(w) {
      when w is {
        Weight { .. } -> True
        Group { members, .. } -> sum_ge_one(members)
      }
    },
  )
}

fn sum_ge_one(fs: List<Fraction>) -> Bool {
  let (num_acc, den_acc) = sum_all(fs, 0, 1)
  num_acc >= den_acc
}

fn sum_all(fs: List<Fraction>, num_acc: Int, den_acc: Int) -> (Int, Int) {
  when fs is {
    [] -> (num_acc, den_acc)
    [Fraction { num, den }, ..rest] ->
      sum_all(rest, num_acc * den + num * den_acc, den_acc * den)
  }
}

// ---------------------------------------------------------
// Evaluation
// ---------------------------------------------------------

/// Whether a declared threshold can authorize over `n` commitments: a numeric threshold always can, a weighted one only
/// when its weights number exactly the commitments (the model's member width). A declaration of fewer weights than
/// commitments may be made at an inception, and no signer list satisfies it afterwards.
pub fn spans(threshold: Threshold, n: Int) -> Bool {
  when threshold is {
    Unweighted(_) -> True
    Weighted(clauses) -> sum_lengths(clauses) == n
  }
}

/// Evaluate a threshold against `n` (the key count) and the positions whose
/// signature verified, as the model's `Threshold.satisfied` does: `Unweighted(m)` is satisfied when `0 < m <= n` and at
/// least `m` distinct in-range positions signed (a numeric zero never authorizes, with every key signed too);
/// `Weighted` is satisfied when it has clauses, each non-empty with positive denominators, whose weights number exactly the
/// `n` keys (a rule over a prefix of the keys authorizes nothing), and the AND over clauses, each clause satisfied when
/// the exact rational sum of its signed weights is `>= 1`. Deterministic and order-independent within a clause.
pub fn evaluate(threshold: Threshold, n: Int, signers: List<Int>) -> Bool {
  let valid = list.filter(list.unique(signers), fn(p) { p >= 0 && p < n })
  when threshold is {
    Unweighted(m) -> m >= 1 && m <= n && list.length(valid) >= m
    Weighted(clauses) ->
      !list.is_empty(clauses) && list.all(clauses, clause_formed) && sum_lengths(
        clauses,
      ) == n && all_clauses_satisfied(clauses, 0, valid)
  }
}

fn clause_formed(clause: List<Weight>) -> Bool {
  !list.is_empty(clause) && list.all(
    clause,
    fn(w) {
      list.all(weight_fractions(w), fn(f) { f.den > 0 }) && when w is {
        Group { members, .. } -> !list.is_empty(members)
        _ -> True
      }
    },
  )
}

fn all_clauses_satisfied(
  clauses: List<List<Weight>>,
  off: Int,
  signers: List<Int>,
) -> Bool {
  when clauses is {
    [] -> True
    [c, ..rest] ->
      clause_satisfied(c, off, signers) && all_clauses_satisfied(
        rest,
        off + clause_width(c),
        signers,
      )
  }
}

fn clause_satisfied(ws: List<Weight>, pos: Int, signers: List<Int>) -> Bool {
  let (num_acc, den_acc) = sum_signed(ws, pos, signers, 0, 1)
  num_acc >= den_acc
}

fn sum_signed(
  ws: List<Weight>,
  pos: Int,
  signers: List<Int>,
  num_acc: Int,
  den_acc: Int,
) -> (Int, Int) {
  when ws is {
    [] -> (num_acc, den_acc)
    [Weight { num, den }, ..rest] -> {
      let (na, da) = if list.has(signers, pos) {
        (num_acc * den + num * den_acc, den_acc * den)
      } else {
        (num_acc, den_acc)
      }
      sum_signed(rest, pos + 1, signers, na, da)
    }
    [Group { outer, members }, ..rest] -> {
      // a group consumes its members' positions; its outer weight counts when the signed members sum to one
      let (inner_num, inner_den) = sum_members(members, pos, signers, 0, 1)
      let (na, da) = if inner_num >= inner_den {
        (num_acc * outer.den + outer.num * den_acc, den_acc * outer.den)
      } else {
        (num_acc, den_acc)
      }
      sum_signed(rest, pos + list.length(members), signers, na, da)
    }
  }
}

fn sum_members(
  fs: List<Fraction>,
  pos: Int,
  signers: List<Int>,
  num_acc: Int,
  den_acc: Int,
) -> (Int, Int) {
  when fs is {
    [] -> (num_acc, den_acc)
    [Fraction { num, den }, ..rest] -> {
      let (na, da) = if list.has(signers, pos) {
        (num_acc * den + num * den_acc, den_acc * den)
      } else {
        (num_acc, den_acc)
      }
      sum_members(rest, pos + 1, signers, na, da)
    }
  }
}
