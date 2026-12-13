//// The attestation minting policy of checkpoint freshness (#731, slice 2): the Lean `Action.mint` and `Action.burn`
//// (lean/CardanoKeri/Freshness/Machine.lean) over witness-signed key-state replies.
////
//// Lean name -> Aiken: Action.mint -> mint_verdict, the refusals expiredValidity, noReplies, replyNotHeld,
//// duplicateWitness, notCheckpointState, unlistedWitness, futureDated -> ExpiredValidity, NoReplies, ReplyNotHeld,
//// DuplicateWitness, NotCheckpointState, UnlistedWitness, FutureDated; attestationOf -> the `Attestation` of `Minted`.
//// The Lean's `disagreeingReplies` has no constructor: it holds by construction (below).
////
//// Technical choices, declared on the design page (docs/design/checkpoint-freshness.md, "The minting policy") before this
//// code relies on them:
////
//// - D10 The checkpoint. The redeemer names the registry's seed and the identifier. The policy requires a reference input
////   holding exactly one unit of the identifier's representative asset (`consumer.representative_asset`: the state policy
////   and the hash of the Active preimage of the registry asset and the identifier's text) and reads its inline datum as a
////   version 2 Live datum for that identifier. Another datum, a termination-pending one, or none is the model's
////   `checkpointState = none`. The address is not checked.
//// - D11 Reply form. A reply is a keripy `rpy` on route `/ksn/<witness>` with its non-transferable signature. The facts the
////   replies agree on are carried once per transaction; what differs is carried per reply. The policy rebuilds each reply's
////   exact bytes and verifies the Ed25519 signature with the key at the reply's position in the checkpoint's witness list.
////   Because every reply is rebuilt from one carried record, replies that state different facts cannot all verify: the
////   Lean's `disagreeingReplies` holds by construction and shows on chain as `ReplyNotHeld`. The reply's date is its own
////   top-level `dt`, not the state's `a.dt`.
//// - D12 Structural clauses. `replyNotHeld` is a signature that does not verify (and a route that is not the listed
////   witness's text); `duplicateWitness` and `unlistedWitness` are positions that are not strictly increasing or are outside
////   the list; `expiredValidity` is the ledger's check plus the refusal of a transaction without a finite upper bound; the
////   controller's unwillingness is off chain. `MalformedReply` is no clause of the model: a reply or a date not in the fixed
////   keripy form.
//// - D13 State comparison. The carried facts equal the datum: `ee.s` is its `sn`, `kt`, `k`, `nt`, `n` its key material, `b`
////   (the raw witness keys rendered as `B` texts) and `bt` its witnesses and `toad`. `ee.d` is not compared (the datum holds
////   no establishment digest). Only unweighted thresholds are rendered; a weighted threshold is refused as not naming the
////   checkpoint.
//// - D7 Dates. keripy writes `dt` as fixed-width UTC text. The upper bound is rendered once as text of the same width and
////   each `dt` is compared with it as bytes; only the oldest `dt` is parsed, to milliseconds, truncated.
////
//// The check runs in the Lean's order for the clauses a transaction can exhibit; where the key state is missing, signatures
//// have no key to verify against and the refusal is `NotCheckpointState`.

use aiken/builtin.{
  append_bytearray, index_bytearray, length_of_bytearray, slice_bytearray,
}
use aiken/collection/list
use aiken/crypto.{verify_ed25519_signature}
use aiken/interval.{Finite}
use aiken/primitive/bytearray
use cardano/assets.{PolicyId, quantity_of}
use cardano/transaction.{InlineDatum, Input, OutputReference, ValidityRange}
use cardano_keri/checkpoint/qualified
use cardano_keri/checkpoint/registration.{threshold_json}
use cardano_keri/checkpoint/threshold as spelled
use cardano_keri/consumer.{ActivePreimage, StatePreimage, Token}
use cardano_keri/consumer_checkpoint_datum as decoder
use cardano_keri/consumer_checkpoint_datum.{Unweighted, Weighted}
use cardano_keri/consumer_identity_bytes as concrete
use cardano_keri/freshness.{
  Attestation, Position, PresentedAttestation, live_position,
}

/// What every reply of one transaction states, carried once (D11). Every field is the text keripy writes.
pub type Carried {
  s: ByteArray,
  p: ByteArray,
  d: ByteArray,
  et: ByteArray,
  kt: ByteArray,
  k: List<ByteArray>,
  nt: ByteArray,
  n: List<ByteArray>,
  bt: ByteArray,
  b: List<ByteArray>,
  c: ByteArray,
  ee_s: ByteArray,
  ee_d: ByteArray,
  br: ByteArray,
  ba: ByteArray,
  di: ByteArray,
}

/// What differs per reply (D11): the position of the signing witness in the checkpoint's list and the witness's text in
/// the route, the reply's own digest and date, the first-seen ordinal and date of the state, and the signature.
pub type ReplyParts {
  position: Int,
  witness: ByteArray,
  said: ByteArray,
  dt: ByteArray,
  f: ByteArray,
  adt: ByteArray,
  signature: ByteArray,
}

/// The redeemer of a mint: the registry's seed, the identifier, the facts and the replies.
pub type MintRedeemer {
  seed: OutputReference,
  aid: ByteArray,
  carried: Carried,
  replies: List<ReplyParts>,
}

/// The refusals of Lean `Action.mint`, in the order it checks them, with the clauses that are structural on chain
/// folded as declared (D11, D12), and `MalformedReply` for a reply or a date not in the fixed keripy form (D7).
pub type MintRefusal {
  ExpiredValidity
  NoReplies
  ReplyNotHeld
  DuplicateWitness
  NotCheckpointState
  UnlistedWitness
  FutureDated
  MalformedReply
}

pub type MintVerdict {
  Minted(PresentedAttestation)
  Refused(MintRefusal)
}

// ---------------------------------------------------------------------------
// Text
// ---------------------------------------------------------------------------

fn hex_digit(d: Int) -> Int {
  if d < 10 {
    d + 48
  } else {
    d + 87
  }
}

/// keripy's integer spelling: lowercase hexadecimal without leading zeros.
pub fn hex(n: Int) -> ByteArray {
  if n < 16 {
    builtin.cons_bytearray(hex_digit(n), #"")
  } else {
    append_bytearray(
      hex(n / 16),
      builtin.cons_bytearray(hex_digit(n % 16), #""),
    )
  }
}

/// The value of keripy's integer spelling, `None` for anything else: empty, longer than sixteen digits, a character that
/// is not a lowercase hexadecimal digit, or a leading zero.
pub fn hex_value(text: ByteArray) -> Option<Int> {
  let n = length_of_bytearray(text)
  if n == 0 || n > 16 || n > 1 && index_bytearray(text, 0) == 48 {
    None
  } else {
    hex_from(text, 0, n, 0)
  }
}

fn hex_from(text: ByteArray, at: Int, n: Int, acc: Int) -> Option<Int> {
  if at == n {
    Some(acc)
  } else {
    let c = index_bytearray(text, at)
    if c >= 48 && c <= 57 {
      hex_from(text, at + 1, n, acc * 16 + c - 48)
    } else if c >= 97 && c <= 102 {
      hex_from(text, at + 1, n, acc * 16 + c - 87)
    } else {
      None
    }
  }
}

/// A threshold as keripy writes it in a reply, a JSON value: the quoted hexadecimal count of an unweighted threshold
/// (`"0"` for the empty next keys of an abandoned checkpoint), the array of fraction strings of a weighted one, an array of
/// arrays when it has several clauses (`checkpoint/registration.respell_threshold`, the spelling the registration rebuilds
/// signed inception events with). Group weights are not read by the consumer decoder of the checkpoint (Lean `threshold?`):
/// such a datum is not a Live checkpoint and nothing is rendered.
fn threshold_text(t: Data) -> Option<ByteArray> {
  when decoder.threshold(t) is {
    Some(Unweighted(m)) -> Some(threshold_json(spelled.Unweighted(m)))
    Some(Weighted(clauses)) ->
      Some(
        threshold_json(
          spelled.Weighted(
            list.map(
              clauses,
              fn(clause) {
                list.map(
                  clause,
                  fn(w) { spelled.Weight { num: w.1st, den: w.2nd } },
                )
              },
            ),
          ),
        ),
      )
    None -> None
  }
}

fn qualify_all(code: Int, raws: List<ByteArray>) -> List<ByteArray> {
  list.map(raws, fn(raw) { qualified.qualify(code, raw) })
}

// ---------------------------------------------------------------------------
// Dates (D7)
// ---------------------------------------------------------------------------

fn digit(b: ByteArray, i: Int) -> Int {
  index_bytearray(b, i) - 48
}

fn is_digit(b: ByteArray, i: Int) -> Bool {
  let c = index_bytearray(b, i)
  c >= 48 && c <= 57
}

fn digits(b: ByteArray, from: Int, n: Int, acc: Int) -> Int {
  if n == 0 {
    acc
  } else {
    digits(b, from + 1, n - 1, acc * 10 + digit(b, from))
  }
}

/// `YYYY-MM-DDTHH:MM:SS.ffffff+00:00`: thirty-two bytes, digits where a date has them, UTC only.
pub fn fixed_form(dt: ByteArray) -> Bool {
  length_of_bytearray(dt) == 32 && slice_bytearray(26, 6, dt) == "+00:00" && index_bytearray(
    dt,
    4,
  ) == 45 && index_bytearray(dt, 7) == 45 && index_bytearray(dt, 10) == 84 && index_bytearray(
    dt,
    13,
  ) == 58 && index_bytearray(dt, 16) == 58 && index_bytearray(dt, 19) == 46 && all_digits(
    dt,
    0,
  )
}

// every position of the mask that is not a separator holds a digit
fn all_digits(dt: ByteArray, at: Int) -> Bool {
  if at >= 26 {
    True
  } else if at == 4 || at == 7 || at == 10 || at == 13 || at == 16 || at == 19 {
    all_digits(dt, at + 1)
  } else {
    is_digit(dt, at) && all_digits(dt, at + 1)
  }
}

/// Days from 1970-01-01 of a proleptic Gregorian date.
fn days_from_civil(y: Int, m: Int, d: Int) -> Int {
  let y1 = if m <= 2 {
    y - 1
  } else {
    y
  }
  let era = y1 / 400
  let yoe = y1 - era * 400
  let mp = ( m + 9 ) % 12
  let doy = ( 153 * mp + 2 ) / 5 + d - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468
}

/// POSIX milliseconds of a date in fixed form, the microseconds dropped: never later than the true date.
pub fn date_ms(dt: ByteArray) -> Int {
  let month = digits(dt, 5, 2, 0)
  let day = digits(dt, 8, 2, 0)
  let days = days_from_civil(digits(dt, 0, 4, 0), month, day)
  ( ( days * 24 + digits(dt, 11, 2, 0) ) * 60 + digits(dt, 14, 2, 0) ) * 60_000 + digits(
    dt,
    17,
    2,
    0,
  ) * 1000 + digits(dt, 20, 3, 0)
}

fn padded(n: Int, width: Int) -> ByteArray {
  let h = decimal(n)
  slice_bytearray(
    length_of_bytearray(h) + 10 - width,
    width,
    append_bytearray("0000000000", h),
  )
}

fn decimal(n: Int) -> ByteArray {
  if n < 10 {
    builtin.cons_bytearray(n + 48, #"")
  } else {
    append_bytearray(decimal(n / 10), builtin.cons_bytearray(n % 10 + 48, #""))
  }
}

/// The fixed-form text of POSIX milliseconds, microseconds zero; `None` outside the years 0000 to 9999.
pub fn date_text(ms: Int) -> Option<ByteArray> {
  if ms < 0 || ms >= 253_402_300_800_000 {
    None
  } else {
    let days = ms / 86_400_000
    let z = days + 719_468
    let era = z / 146_097
    let doe = z - era * 146_097
    let yoe = ( doe - doe / 1460 + doe / 36_524 - doe / 146_096 ) / 365
    let doy = doe - ( 365 * yoe + yoe / 4 - yoe / 100 )
    let mp = ( 5 * doy + 2 ) / 153
    let day = doy - ( 153 * mp + 2 ) / 5 + 1
    let month = if mp < 10 {
      mp + 3
    } else {
      mp - 9
    }
    let year = yoe + era * 400 + if month <= 2 {
      1
    } else {
      0
    }
    let rest = ms % 86_400_000
    Some(
      bytearray.concat(
        bytearray.concat(
          bytearray.concat(
            bytearray.concat(padded(year, 4), "-"),
            bytearray.concat(padded(month, 2), "-"),
          ),
          bytearray.concat(padded(day, 2), "T"),
        ),
        bytearray.concat(
          bytearray.concat(
            bytearray.concat(padded(rest / 3_600_000, 2), ":"),
            bytearray.concat(padded(rest / 60_000 % 60, 2), ":"),
          ),
          bytearray.concat(
            bytearray.concat(padded(rest / 1000 % 60, 2), "."),
            bytearray.concat(padded(rest % 1000, 3), "000+00:00"),
          ),
        ),
      ),
    )
  }
}

/// The upper bound of the validity range as the Lean's `upper`: its value if the bound is inclusive. An exclusive bound is
/// one millisecond earlier: the transaction is not valid at it. None: no finite bound, or one the date text cannot spell.
fn upper_of(range: ValidityRange) -> Option<Int> {
  when range.upper_bound.bound_type is {
    Finite(t) -> {
      let last = if range.upper_bound.is_inclusive {
        t
      } else {
        t - 1
      }
      when date_text(last) is {
        Some(_) -> Some(last)
        None -> None
      }
    }
    _ -> None
  }
}

// ---------------------------------------------------------------------------
// The reply body (D11)
// ---------------------------------------------------------------------------

fn quoted_list(texts: List<ByteArray>) -> ByteArray {
  when texts is {
    [] -> #""
    [t] -> bytearray.concat("\"", bytearray.concat(t, "\""))
    [t, ..rest] ->
      bytearray.concat(
        "\"",
        bytearray.concat(t, bytearray.concat("\",", quoted_list(rest))),
      )
  }
}

/// Everything of a reply after its own date, route, `f` and `adt` that the replies share: from `"et"` to the end.
fn shared_tail(c: Carried) -> ByteArray {
  bytearray.concat(
    bytearray.concat(
      bytearray.concat(
        bytearray.concat("\",\"et\":\"", c.et),
        bytearray.concat("\",\"kt\":", c.kt),
      ),
      bytearray.concat(
        bytearray.concat(",\"k\":[", quoted_list(c.k)),
        bytearray.concat("],\"nt\":", c.nt),
      ),
    ),
    bytearray.concat(
      bytearray.concat(
        bytearray.concat(",\"n\":[", quoted_list(c.n)),
        bytearray.concat("],\"bt\":\"", c.bt),
      ),
      bytearray.concat(
        bytearray.concat("\",\"b\":[", quoted_list(c.b)),
        bytearray.concat(
          bytearray.concat("],\"c\":[", c.c),
          bytearray.concat(
            bytearray.concat("],\"ee\":{\"s\":\"", c.ee_s),
            bytearray.concat(
              bytearray.concat("\",\"d\":\"", c.ee_d),
              bytearray.concat(
                bytearray.concat("\",\"br\":[", c.br),
                bytearray.concat(
                  bytearray.concat("],\"ba\":[", c.ba),
                  bytearray.concat(
                    "]},\"di\":\"",
                    bytearray.concat(c.di, "\"}}"),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  )
}

/// From the opening of `a` to `"f":"`: the same for every reply of the transaction.
fn shared_head(aid: ByteArray, c: Carried) -> ByteArray {
  bytearray.concat(
    bytearray.concat(
      bytearray.concat("\",\"a\":{\"vn\":[1,0],\"i\":\"", aid),
      bytearray.concat("\",\"s\":\"", c.s),
    ),
    bytearray.concat(
      bytearray.concat("\",\"p\":\"", c.p),
      bytearray.concat("\",\"d\":\"", bytearray.concat(c.d, "\",\"f\":\"")),
    ),
  )
}

/// The exact bytes a witness signs for one reply.
fn rebuild(head: ByteArray, tail: ByteArray, r: ReplyParts) -> ByteArray {
  let rest = bytearray.concat(
    bytearray.concat(
      bytearray.concat("_\",\"t\":\"rpy\",\"d\":\"", r.said),
      bytearray.concat("\",\"dt\":\"", r.dt),
    ),
    bytearray.concat(
      bytearray.concat("\",\"r\":\"/ksn/", r.witness),
      bytearray.concat(
        bytearray.concat(head, r.f),
        bytearray.concat(bytearray.concat("\",\"dt\":\"", r.adt), tail),
      ),
    ),
  )
  let size = bytearray.concat("000000", hex(length_of_bytearray(rest) + 22))
  bytearray.concat(
    "{\"v\":\"KERI10JSON",
    bytearray.concat(
      slice_bytearray(length_of_bytearray(size) - 6, 6, size),
      rest,
    ),
  )
}

// ---------------------------------------------------------------------------
// Shapes
// ---------------------------------------------------------------------------

fn one_of_lengths(b: ByteArray, a: Int, c: Int) -> Bool {
  let n = length_of_bytearray(b)
  n == a || n == c
}

/// The facts and the parts are the fixed forms keripy writes where the policy reads them or where a decomposition of
/// the signed bytes could otherwise be ambiguous.
fn well_formed(c: Carried, replies: List<ReplyParts>) -> Bool {
  and {
    hex_value(c.s) != None,
    length_of_bytearray(c.d) == 44,
    length_of_bytearray(c.et) == 3,
    one_of_lengths(c.p, 0, 44),
    length_of_bytearray(c.ee_d) == 44,
    one_of_lengths(c.di, 0, 44),
    list.all(
      replies,
      fn(r) {
        and {
          length_of_bytearray(r.said) == 44,
          length_of_bytearray(r.witness) == 44,
          length_of_bytearray(r.signature) == 64,
          length_of_bytearray(r.adt) == 32,
          hex_value(r.f) != None,
          fixed_form(r.dt),
        }
      },
    ),
  }
}

// ---------------------------------------------------------------------------
// The check
// ---------------------------------------------------------------------------

/// The clauses against the checkpoint, in the Lean's order. `texts` are the witness list rendered as `B` texts.
fn judge(
  c: Position,
  r: MintRedeemer,
  upper: Int,
  registry: ByteArray,
) -> MintVerdict {
  let witnesses = c.witnesses
  let texts = qualify_all(qualified.code_b, witnesses)
  let head = shared_head(r.aid, r.carried)
  let tail = shared_tail(r.carried)
  if !all_held(r.replies, -1, witnesses, texts, head, tail) {
    Refused(ReplyNotHeld)
  } else if !strictly_increasing(r.replies, -1) {
    Refused(DuplicateWitness)
  } else if !list.all(
    r.replies,
    fn(reply) { reply.position >= 0 && reply.position < list.length(witnesses) },
  ) {
    Refused(UnlistedWitness)
  } else if !names_state(c, r, texts) {
    Refused(NotCheckpointState)
  } else {
    // dates: each no later than the upper bound as text, the oldest parsed
    expect Some(bound) = date_text(upper)
    let dates = list.map(r.replies, fn(reply) { reply.dt })
    if list.any(dates, fn(dt) { bytearray.compare(dt, bound) == Greater }) {
      Refused(FutureDated)
    } else {
      expect [first, ..rest] = dates
      let oldest = list.foldr(
        rest,
        first,
        fn(dt, acc) {
          if bytearray.compare(dt, acc) == Less {
            dt
          } else {
            acc
          }
        },
      )
      expect Some(s) = hex_value(r.carried.s)
      Minted(
        PresentedAttestation {
          registry,
          aid: c.aid,
          attestation: Attestation {
            s,
            d: r.carried.d,
            ee: c.sn,
            k: c.k,
            n: c.n,
            attested_at: date_ms(oldest),
            count: list.length(r.replies),
          },
        },
      )
    }
  }
}

/// Every reply the policy can judge is held: its position names a listed witness whose text is the route and whose key
/// verifies the signature over the rebuilt bytes. A reply at a position outside the list has no key; a reply at or before the
/// previous position is a second reply of a witness already counted, which the position clause refuses next.
fn all_held(
  replies: List<ReplyParts>,
  after: Int,
  witnesses: List<ByteArray>,
  texts: List<ByteArray>,
  head: ByteArray,
  tail: ByteArray,
) -> Bool {
  when replies is {
    [] -> True
    [reply, ..rest] -> {
      let held = if reply.position <= after {
        True
      } else {
        when
          (list.at(witnesses, reply.position), list.at(texts, reply.position))
        is {
          (Some(key), Some(text)) ->
            reply.witness == text && verify_ed25519_signature(
              key,
              rebuild(head, tail, reply),
              reply.signature,
            )
          _ -> True
        }
      }
      held && all_held(rest, reply.position, witnesses, texts, head, tail)
    }
  }
}

fn strictly_increasing(replies: List<ReplyParts>, after: Int) -> Bool {
  when replies is {
    [] -> True
    [r, ..rest] -> r.position > after && strictly_increasing(rest, r.position)
  }
}

/// The carried facts are the checkpoint's (D13): the identifier, the establishment position, the key material and the
/// witness roster with its threshold.
fn names_state(c: Position, r: MintRedeemer, texts: List<ByteArray>) -> Bool {
  let f = r.carried
  and {
    r.aid == c.aid,
    f.ee_s == hex(c.sn),
    Some(f.kt) == threshold_text(c.k.threshold),
    f.k == c.k.digests,
    Some(f.nt) == threshold_text(c.n.threshold),
    f.n == qualify_all(qualified.code_e, c.n.digests),
    f.bt == hex(c.toad),
    f.b == texts,
  }
}

/// Lean `Action.mint` over a redeemer, the transaction's reference inputs and its validity range.
pub fn mint_verdict(
  state_policy: PolicyId,
  application_policy: PolicyId,
  redeemer: MintRedeemer,
  reference_inputs: List<Input>,
  validity_range: ValidityRange,
) -> MintVerdict {
  when upper_of(validity_range) is {
    None -> Refused(ExpiredValidity)
    Some(upper) ->
      if list.is_empty(redeemer.replies) {
        Refused(NoReplies)
      } else if !well_formed(redeemer.carried, redeemer.replies) {
        Refused(MalformedReply)
      } else {
        let registry = concrete.hash(
          concrete.code(
            StatePreimage {
              seed: redeemer.seed,
              application: application_policy,
            },
          ),
        )
        let asset = concrete.hash(
          concrete.code(
            ActivePreimage {
              registry: Token { policy: state_policy, name: registry },
              key: redeemer.aid,
            },
          ),
        )
        when
          list.find(
            reference_inputs,
            fn(i) { quantity_of(i.output.value, state_policy, asset) == 1 },
          )
        is {
          None -> Refused(NotCheckpointState)
          Some(i) ->
            when i.output.datum is {
              InlineDatum(datum) ->
                when live_position(datum) is {
                  Some(c) -> judge(c, redeemer, upper, registry)
                  None -> Refused(NotCheckpointState)
                }
              _ -> Refused(NotCheckpointState)
            }
        }
      }
  }
}
