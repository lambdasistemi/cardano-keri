//// The spellings of a threshold that keripy admits, read from the signed bytes: what a controller may sign for the
//// threshold the datum holds. The model abstracts over the spelling, so every spelling here denotes the same modeled
//// threshold as the canonical one; the binder rebuilds the signed event with the spelling it finds and compares the
//// whole event, so the bytes that were signed are the bytes that bind.
////
//// A count is a JSON string holding a base 16 integer as Python reads one (optional spaces, an optional plus sign, an
//// optional `0x`, digits of either case with single underscores between two digits, leading zeros) or a JSON number of
//// decimal digits. A weighted threshold is an array of weights (one clause), or an array of such arrays (clauses), each
//// weight a JSON string holding a fraction as Python reads one (optional spaces, an optional plus sign, decimal digits
//// with single underscores, an optional `/` and a denominator: `1`, `1/1`, ` 1/2`), or a group, an object of
//// the outer weight to the array of its members. The threshold is compact JSON, as the rest of the event; a spelling
//// outside this grammar (an escape, a decimal point, a space between tokens) denotes nothing and is refused.
//// Two spellings denote the same weight when their numerators and denominators are the same integers, whatever their
//// digits, signs and spaces: `1/2`, ` 1/2`, `+01/2`. A fraction is kept as declared, as the datum does: `2/4` is not `1/2`.

use aiken/builtin
use aiken/collection/list
use aiken/primitive/bytearray
use cardano_keri/checkpoint/threshold.{
  Group, Threshold, Unweighted, Weight, Weighted,
}

fn at(raw: ByteArray, i: Int) -> Int {
  if i < builtin.length_of_bytearray(raw) {
    builtin.index_bytearray(raw, i)
  } else {
    -1
  }
}

fn digit(b: Int, base: Int) -> Int {
  if b >= 48 && b <= 57 {
    b - 48
  } else if base == 16 && b >= 97 && b <= 102 {
    b - 87
  } else if base == 16 && b >= 65 && b <= 70 {
    b - 55
  } else {
    -1
  }
}

fn skip_spaces(raw: ByteArray, i: Int) -> Int {
  let n = space_len(raw, i)
  if n > 0 {
    skip_spaces(raw, i + n)
  } else {
    i
  }
}

// The bytes of the space at `i`, as Python's `int` and `Fraction` read one: a space, or the JSON escape of a tab, a line feed, a
// carriage return, a form feed or a vertical tab. None is nothing.
fn space_len(raw: ByteArray, i: Int) -> Int {
  let b = at(raw, i)
  let c = at(raw, i + 1)
  if b == 32 {
    1
  } else if b == 92 {
    if c == 116 || c == 110 || c == 114 || c == 102 {
      2
    } else if c == 117 && has_at(raw, i + 2, "000b") {
      6
    } else {
      0
    }
  } else {
    0
  }
}

// The digits of a number in `base` from `i`, and the position after them: a single underscore only between two digits. No
// digit at `i` leaves the position at `i`.
fn uint(raw: ByteArray, i: Int, base: Int) -> (Int, Int) {
  let d = digit(at(raw, i), base)
  if d < 0 {
    (0, i)
  } else {
    uint_rest(raw, i + 1, base, d)
  }
}

fn uint_rest(raw: ByteArray, i: Int, base: Int, acc: Int) -> (Int, Int) {
  let b = at(raw, i)
  let d = digit(b, base)
  if d >= 0 {
    uint_rest(raw, i + 1, base, acc * base + d)
  } else if b == 95 && digit(at(raw, i + 1), base) >= 0 {
    uint_rest(raw, i + 1, base, acc)
  } else {
    (acc, i)
  }
}

// The closing quote of the string that opens at `i`: an escape is skipped with the byte it escapes, and no control character
// stands unescaped.
fn close_of(raw: ByteArray, i: Int) -> Int {
  let b = at(raw, i)
  if b == 34 {
    i
  } else if b < 32 {
    -1
  } else if b == 92 {
    close_of(raw, i + 2)
  } else {
    close_of(raw, i + 1)
  }
}

// Whether the content of the string from `from` to `close` is a count of value `m`: what Python's `int(content, 16)` reads.
fn hex_is(raw: ByteArray, from: Int, close: Int, m: Int) -> Bool {
  let i1 = skip_spaces(raw, from)
  let sign = at(raw, i1)
  let i2 = if sign == 43 || sign == 45 {
    i1 + 1
  } else {
    i1
  }
  let i3 = if at(raw, i2) == 48 && (
    at(raw, i2 + 1) == 120 || at(raw, i2 + 1) == 88
  ) {
    if digit(at(raw, i2 + 2), 16) >= 0 {
      i2 + 2
    } else if at(raw, i2 + 2) == 95 && digit(at(raw, i2 + 3), 16) >= 0 {
      i2 + 3
    } else {
      i2
    }
  } else {
    i2
  }
  let (v, j) = uint(raw, i3, 16)
  let signed = if sign == 45 {
    -v
  } else {
    v
  }
  j > i3 && skip_spaces(raw, j) == close && signed == m
}

// Whether the content of the string from `from` to `close` is a fraction of numerator `num` and denominator `den`.
fn fraction_content(
  raw: ByteArray,
  from: Int,
  close: Int,
  num: Int,
  den: Int,
) -> Bool {
  let i1 = skip_spaces(raw, from)
  let i2 = if at(raw, i1) == 43 {
    i1 + 1
  } else {
    i1
  }
  let (n, j) = uint(raw, i2, 10)
  if j == i2 || n != num {
    False
  } else if at(raw, j) == 47 {
    let (d, k) = uint(raw, j + 1, 10)
    k > j + 1 && d > 0 && d == den && skip_spaces(raw, k) == close
  } else {
    den == 1 && skip_spaces(raw, j) == close
  }
}

// The weight string at `pos` when it is a fraction of numerator `num` and denominator `den`: the position after its closing quote.
fn fraction_is(raw: ByteArray, pos: Int, num: Int, den: Int) -> Option<Int> {
  if at(raw, pos) != 34 {
    None
  } else {
    let close = close_of(raw, pos + 1)
    if close >= 0 && fraction_content(raw, pos + 1, close, num, den) {
      Some(close + 1)
    } else {
      None
    }
  }
}

// The member fractions of a group, one by one, from after its `[`: the position after its `]`.
fn members_are(
  raw: ByteArray,
  pos: Int,
  members: List<threshold.Fraction>,
) -> Option<Int> {
  when members is {
    [] -> None
    [m, ..rest] ->
      when fraction_is(raw, pos, m.num, m.den) is {
        None -> None
        Some(next) ->
          if rest == [] {
            if at(raw, next) == 93 {
              Some(next + 1)
            } else {
              None
            }
          } else if at(raw, next) == 44 {
            members_are(raw, next + 1, rest)
          } else {
            None
          }
      }
  }
}

// The weight at `pos`: a string fraction, or a group `{"outer":["member",...]}`, equal to `w` as numbers.
fn weight_is(raw: ByteArray, pos: Int, w: Weight) -> Option<Int> {
  when w is {
    Weight { num, den } -> fraction_is(raw, pos, num, den)
    Group { outer, members } ->
      if at(raw, pos) == 123 {
        when fraction_is(raw, pos + 1, outer.num, outer.den) is {
          None -> None
          Some(next) ->
            if at(raw, next) == 58 && at(raw, next + 1) == 91 {
              when members_are(raw, next + 2, members) is {
                Some(after) ->
                  if at(raw, after) == 125 {
                    Some(after + 1)
                  } else {
                    None
                  }
                None -> None
              }
            } else {
              None
            }
        }
      } else {
        None
      }
  }
}

// The weights of a clause, one by one, from after its `[`: the position after its `]`.
fn clause_is(raw: ByteArray, pos: Int, weights: List<Weight>) -> Option<Int> {
  when weights is {
    [] -> None
    [w, ..rest] ->
      when weight_is(raw, pos, w) is {
        None -> None
        Some(next) ->
          if rest == [] {
            if at(raw, next) == 93 {
              Some(next + 1)
            } else {
              None
            }
          } else if at(raw, next) == 44 {
            clause_is(raw, next + 1, rest)
          } else {
            None
          }
      }
  }
}

// The clauses of a nested array, each an array, from after the outer `[`: the position after the outer `]`.
fn clauses_are(
  raw: ByteArray,
  pos: Int,
  clauses: List<List<Weight>>,
) -> Option<Int> {
  when clauses is {
    [] -> None
    [c, ..rest] ->
      if at(raw, pos) != 91 {
        None
      } else {
        when clause_is(raw, pos + 1, c) is {
          None -> None
          Some(next) ->
            if rest == [] {
              if at(raw, next) == 93 {
                Some(next + 1)
              } else {
                None
              }
            } else if at(raw, next) == 44 {
              clauses_are(raw, next + 1, rest)
            } else {
              None
            }
        }
      }
  }
}

/// The threshold spelled at `pos` of the signed bytes, when it denotes `expected`: the position after its last byte.
/// `None` when what stands there is no spelling of a threshold in the grammar above, or denotes another threshold. The
/// bytes are read against the datum's threshold in step, weight by weight.
pub fn spelled(raw: ByteArray, pos: Int, expected: Threshold) -> Option<Int> {
  let b = at(raw, pos)
  when expected is {
    Unweighted(m) ->
      if b == 34 {
        let close = close_of(raw, pos + 1)
        if close >= 0 && hex_is(raw, pos + 1, close, m) {
          Some(close + 1)
        } else {
          None
        }
      } else if b >= 48 && b <= 57 {
        // a JSON number of decimal digits: no leading zero
        let (v, end) = plain_rest(raw, pos, 0)
        if v == m && ( b != 48 || end == pos + 1 ) {
          Some(end)
        } else {
          None
        }
      } else {
        None
      }
    Weighted(clauses) ->
      if b != 91 {
        None
      } else if at(raw, pos + 1) == 91 {
        clauses_are(raw, pos + 1, clauses)
      } else {
        when clauses is {
          [only] -> clause_is(raw, pos + 1, only)
          _ -> None
        }
      }
  }
}

// The value of a JSON number of decimal digits from `i` and the position after it.
fn plain_rest(raw: ByteArray, i: Int, acc: Int) -> (Int, Int) {
  let d = digit(at(raw, i), 10)
  if d >= 0 {
    plain_rest(raw, i + 1, acc * 10 + d)
  } else {
    (acc, i)
  }
}

/// Whether `segment` stands at `pos` (never negative) of the signed bytes: a slice that runs past the end is shorter than
/// the segment, so it is never equal.
pub fn has_at(raw: ByteArray, pos: Int, segment: ByteArray) -> Bool {
  builtin.slice_bytearray(pos, bytearray.length(segment), raw) == segment
}

/// `segment` at `pos` and then the count spelled after it, when it denotes `expected`: the position after the count.
pub fn counted(
  raw: ByteArray,
  pos: Int,
  segment: ByteArray,
  expected: Int,
) -> Option<Int> {
  if has_at(raw, pos, segment) {
    spelled(raw, pos + bytearray.length(segment), Unweighted(expected))
  } else {
    None
  }
}

/// The signed bytes from `pos` to the end of `tail`, in the order of the event: `head`, the spelling of the current
/// threshold, `middle`, the spelling of the next threshold, `before_toad`, the spelling of the witness threshold,
/// `tail`. The position after `tail`, or nothing when a literal segment differs from the bytes or a count or threshold is
/// not a spelling of the one the datum holds. This is the full-event comparison with the values read as signed
/// instead of rebuilt in one spelling.
pub fn spelled_from(
  raw: ByteArray,
  pos: Int,
  head: ByteArray,
  current: Threshold,
  middle: ByteArray,
  next: Threshold,
  before_toad: ByteArray,
  toad: Int,
  tail: ByteArray,
) -> Option<Int> {
  if !has_at(raw, pos, head) {
    None
  } else {
    when spelled(raw, pos + bytearray.length(head), current) is {
      None -> None
      Some(after_current) ->
        if !has_at(raw, after_current, middle) {
          None
        } else {
          when spelled(raw, after_current + bytearray.length(middle), next) is {
            None -> None
            Some(after_next) ->
              when counted(raw, after_next, before_toad, toad) is {
                None -> None
                Some(after_toad) ->
                  if has_at(raw, after_toad, tail) {
                    Some(after_toad + bytearray.length(tail))
                  } else {
                    None
                  }
              }
          }
        }
    }
  }
}

/// Whether the threshold spelled where rival evidence points denotes `expected`. The offset names the first byte of the
/// content of a string, or of a number or an array; a string's opening quote is the byte before.
pub fn spelled_at_offset(
  raw: ByteArray,
  offset: Int,
  expected: Threshold,
) -> Bool {
  let start = if offset > 0 && at(raw, offset - 1) == 34 {
    offset - 1
  } else {
    offset
  }
  offset >= 0 && when spelled(raw, start, expected) is {
    Some(_) -> True
    None -> False
  }
}
