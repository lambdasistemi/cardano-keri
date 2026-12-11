//// Convict divergence-enforcement predicates (#106 Slice 4).
////
//// Mirrors the Slice-3 Haskell `Cardano.KERI.AID.Checkpoint.Enforcement`
//// verdict-for-verdict: `EnforcementEvidence` is EE0-EE9-bound before decoded
//// `EventEvidence` reaches the predicates alongside the tip
//// `KeyStateView`. O1 is resolved — all controller and witness signatures
//// verify over `event_bytes` (the full event serialization), never the SAID.
////
//// `enforcement_tests.ak` asserts these verdicts match the Haskell over the
//// committed keripy fixtures (`enforcement_vectors.ak`).

use aiken/builtin
use aiken/collection/list
use aiken/crypto.{verify_ed25519_signature}
use aiken/primitive/bytearray
use cardano_keri/checkpoint/datum.{KeyStateView}
use cardano_keri/checkpoint/event_bound.{max_event_size}
use cardano_keri/checkpoint/event_decoder.{anchor_after}
use cardano_keri/checkpoint/message.{next_key_digest, qb64_aid, qb64_verkey}
use cardano_keri/checkpoint/qualified.{digest_payload}
use cardano_keri/checkpoint/registration.{hex6, list_json}
use cardano_keri/checkpoint/threshold.{Threshold, Unweighted, evaluate}
use cardano_keri/checkpoint/threshold_spelling.{has_at, spelled, token_offset}

// ---------------------------------------------------------
// Signed wire evidence and EE0-EE9 binding
// ---------------------------------------------------------

/// Ratified V1 enforcement wire evidence. Offsets name where each field's content starts in `event_bytes`; the binder derives
/// every position from the event itself and requires the offsets to be those positions, so they never define the decoded
/// content. There is no `said_blank` and no SAID recomputation.
pub type EnforcementEvidence {
  event_bytes: ByteArray,
  off_t: Int,
  off_i: Int,
  off_s: Int,
  off_d: Int,
  off_k: List<Int>,
  off_kt: Int,
  off_n: List<Int>,
  off_nt: Int,
  off_bt: Int,
  native_sn: Int,
  said: ByteArray,
  revealed_keys: List<ByteArray>,
  next_keys: List<ByteArray>,
  cur_threshold: Threshold,
  next_threshold: Threshold,
  toad: Int,
  ctrl_sigs: List<(Int, ByteArray)>,
  wit_sigs: List<(Int, ByteArray)>,
}

/// Structured rejection from the ordered EE0-EE9 wire binder.
pub type EnforcementBindingError {
  EE0EventBytesLength
  EE1EventTypeMismatch
  EE2AidMismatch
  EE3SequenceMismatch
  EE4SaidMismatch
  EE5RevealedKeysMismatch
  EE6CurThresholdMismatch
  EE7NextKeysMismatch
  EE8NextThresholdMismatch
  EE9ToadMismatch
  /// The event is not the complete rotation: the rest of it after the witness threshold is not the two witness lists and
  /// the anchor, then the closing brace at the end of the bytes.
  EE10EventNotComplete
}

/// The binder either returns the decoded event or the exact failed EE axis.
pub type EnforcementBindingVerdict {
  EnforcementBindingValid(EventEvidence)
  EnforcementBindingInvalid(EnforcementBindingError)
}

/// Where a literal segment stands at `pos`: the position after it, or -1 when it does not or `pos` is -1.
fn lit_end(raw: ByteArray, pos: Int, segment: ByteArray) -> Int {
  if pos >= 0 && has_at(raw, pos, segment) {
    pos + bytearray.length(segment)
  } else {
    -1
  }
}

/// Where the spelling of `expected` stands at `pos` ends, or -1.
fn spelled_end(raw: ByteArray, pos: Int, expected: Threshold) -> Int {
  if pos < 0 {
    -1
  } else {
    when spelled(raw, pos, expected) is {
      Some(end) -> end
      None -> -1
    }
  }
}

/// The start of the content of each item of a list of qb64 strings that stands at `pos`, each of width `width`: the quote and
/// the comma between two items are three bytes.
fn item_offsets(pos: Int, count: Int, width: Int) -> List<Int> {
  if count <= 0 {
    []
  } else {
    [pos + 2, ..item_offsets(pos + width + 3, count - 1, width)]
  }
}

/// The complete rotation, bound in the order of the event: each literal segment, each qb64 string and each count or
/// threshold, in the spelling it was signed in, is read where the previous one ends. The evidence's offsets must be the
/// positions the walk derives, the decoded values must be the evidence's, and the witness lists and the anchor must be
/// complete arrays followed by the closing brace at the end of the bytes. The first field that fails, in the order of the
/// event, is the verdict.
pub fn bind_enforcement_evidence(
  aid: ByteArray,
  evidence: EnforcementEvidence,
) -> EnforcementBindingVerdict {
  let raw = evidence.event_bytes
  let size = bytearray.length(raw)
  if size < 1 || size > max_event_size {
    EnforcementBindingInvalid(EE0EventBytesLength)
  } else {
    let at_t = lit_end(
      raw,
      0,
      bytearray.concat(
        bytearray.concat("{\"v\":\"KERI10JSON", hex6(size)),
        "_\",\"t\":\"",
      ),
    )
    let t_ok = at_t >= 0 && evidence.off_t == at_t && has_at(raw, at_t, "rot")
    let at_d = lit_end(
      raw,
      if t_ok {
        at_t + 3
      } else {
        -1
      },
      "\",\"d\":\"",
    )
    let said_qb64 = qb64_aid(evidence.said)
    let d_ok = at_d >= 0 && bytearray.length(evidence.said) == 32 && evidence.off_d == at_d && has_at(
      raw,
      at_d,
      said_qb64,
    )
    let aid_qb64 = qb64_aid(aid)
    let at_i = lit_end(
      raw,
      if at_d >= 0 {
        at_d + 44
      } else {
        -1
      },
      "\",\"i\":\"",
    )
    let i_ok = at_i >= 0 && evidence.off_i == at_i && has_at(
      raw,
      at_i,
      aid_qb64,
    )
    let at_s = lit_end(
      raw,
      if at_i >= 0 {
        at_i + 44
      } else {
        -1
      },
      "\",\"s\":",
    )
    let after_s = spelled_end(raw, at_s, Unweighted(evidence.native_sn))
    let s_ok = after_s >= 0 && evidence.off_s == token_offset(raw, at_s)
    let at_p = lit_end(raw, after_s, ",\"p\":\"")
    let p_ok = at_p >= 0 && digest_payload(
      builtin.slice_bytearray(at_p, 44, raw),
    ) != None
    let at_kt = lit_end(
      raw,
      if p_ok {
        at_p + 44
      } else {
        -1
      },
      "\",\"kt\":",
    )
    let after_kt = spelled_end(raw, at_kt, evidence.cur_threshold)
    let kt_ok = after_kt >= 0 && evidence.off_kt == token_offset(raw, at_kt)
    let keys_json = list_json(list.map(evidence.revealed_keys, qb64_verkey))
    let at_k = lit_end(raw, after_kt, ",\"k\":")
    let k_ok = at_k >= 0 && has_at(raw, at_k, keys_json) && evidence.off_k == item_offsets(
      at_k,
      list.length(evidence.revealed_keys),
      44,
    )
    let at_nt = lit_end(
      raw,
      if k_ok {
        at_k + bytearray.length(keys_json)
      } else {
        -1
      },
      ",\"nt\":",
    )
    let after_nt = spelled_end(raw, at_nt, evidence.next_threshold)
    let nt_ok = after_nt >= 0 && evidence.off_nt == token_offset(raw, at_nt)
    let next_json = list_json(list.map(evidence.next_keys, qb64_aid))
    let at_n = lit_end(raw, after_nt, ",\"n\":")
    let n_ok = at_n >= 0 && has_at(raw, at_n, next_json) && evidence.off_n == item_offsets(
      at_n,
      list.length(evidence.next_keys),
      44,
    )
    let at_bt = lit_end(
      raw,
      if n_ok {
        at_n + bytearray.length(next_json)
      } else {
        -1
      },
      ",\"bt\":",
    )
    let after_bt = spelled_end(raw, at_bt, Unweighted(evidence.toad))
    let bt_ok = after_bt >= 0 && evidence.off_bt == token_offset(raw, at_bt)
    if !t_ok {
      EnforcementBindingInvalid(EE1EventTypeMismatch)
    } else if !d_ok {
      EnforcementBindingInvalid(EE4SaidMismatch)
    } else if !i_ok {
      EnforcementBindingInvalid(EE2AidMismatch)
    } else if !s_ok {
      EnforcementBindingInvalid(EE3SequenceMismatch)
    } else if !p_ok {
      EnforcementBindingInvalid(EE10EventNotComplete)
    } else if !kt_ok {
      EnforcementBindingInvalid(EE6CurThresholdMismatch)
    } else if !k_ok {
      EnforcementBindingInvalid(EE5RevealedKeysMismatch)
    } else if !nt_ok {
      EnforcementBindingInvalid(EE8NextThresholdMismatch)
    } else if !n_ok {
      EnforcementBindingInvalid(EE7NextKeysMismatch)
    } else if !bt_ok {
      EnforcementBindingInvalid(EE9ToadMismatch)
    } else if !complete_after_toad(raw, size, after_bt) {
      EnforcementBindingInvalid(EE10EventNotComplete)
    } else {
      EnforcementBindingValid(
        EventEvidence {
          event_bytes: evidence.event_bytes,
          t: "rot",
          native_sn: evidence.native_sn,
          cesr_aid: aid,
          said: evidence.said,
          revealed_keys: evidence.revealed_keys,
          next_keys: evidence.next_keys,
          cur_threshold: evidence.cur_threshold,
          next_threshold: evidence.next_threshold,
          witnesses: [],
          toad: evidence.toad,
          ctrl_sigs: evidence.ctrl_sigs,
          wit_sigs: evidence.wit_sigs,
        },
      )
    }
  }
}

/// After the witness threshold: the lists of witnesses to cut and to add, the anchor, and the closing brace that ends the
/// bytes. The witness set is not restated by a V1 rotation, so the two lists are read only as complete arrays.
fn complete_after_toad(raw: ByteArray, size: Int, pos: Int) -> Bool {
  let at_br = lit_end(raw, pos, ",\"br\":")
  when
    if at_br >= 0 {
      anchor_after(raw, at_br)
    } else {
      None
    }
  is {
    None -> False
    Some((_, after_br)) -> {
      let at_ba = lit_end(raw, after_br, ",\"ba\":")
      when
        if at_ba >= 0 {
          anchor_after(raw, at_ba)
        } else {
          None
        }
      is {
        None -> False
        Some((_, after_ba)) -> {
          let at_a = lit_end(raw, after_ba, ",\"a\":")
          when
            if at_a >= 0 {
              anchor_after(raw, at_a)
            } else {
              None
            }
          is {
            None -> False
            Some((_, end)) ->
              end + 1 == size && builtin.index_bytearray(raw, end) == 125
          }
        }
      }
    }
  }
}

// ---------------------------------------------------------
// Decoded event evidence (mirrors the Slice-3 `EventEvidence`)
// ---------------------------------------------------------

/// A decoded KERI establishment event: the fields the predicates need plus the
/// raw serialization as the signature target (O1). Signatures are `(index, raw
/// signature)` pairs — `ctrl_sigs` index into `revealed_keys` (the event's own
/// `k`), `wit_sigs` index into the tip datum's stored witness set.
pub type EventEvidence {
  event_bytes: ByteArray,
  t: ByteArray,
  native_sn: Int,
  cesr_aid: ByteArray,
  said: ByteArray,
  revealed_keys: List<ByteArray>,
  next_keys: List<ByteArray>,
  cur_threshold: Threshold,
  next_threshold: Threshold,
  witnesses: List<ByteArray>,
  toad: Int,
  ctrl_sigs: List<(Int, ByteArray)>,
  wit_sigs: List<(Int, ByteArray)>,
}

// ---------------------------------------------------------
// Convict (fork -> tombstone)
// ---------------------------------------------------------

/// A conviction rejection reason (mirrors the Slice-3 `ConvictError`).
pub type ConvictError {
  /// The evidence is not a rotation (`t != "rot"`).
  CvNotRotation
  /// The evidence is for a different AID than the tip.
  CvAidMismatch
  /// The evidence sn is not the tip's `native_sn` (not the same event slot).
  CvSeqMismatch
  /// The evidence does not reveal exactly the tip's `cur_keys`.
  CvRevealMismatch
  /// The verifying controller signatures do not satisfy `cur_threshold`.
  CvQuorumUnsatisfied
  /// The conflicting event's witness receipts number fewer than the tip's
  /// `toad` (an unwitnessed event cannot frame a witnessed identity).
  CvInsufficientReceipts
  /// The evidence agrees with the tip on `kt`/`n`/`nt`/`bt` (the whole conflict
  /// commitment) — not a conflict.
  CvNoConflict
}

/// The conviction verdict. `ConvictValid` ≙ `Right ()`, `ConvictInvalid(e)` ≙
/// `Left e` (mirrors the Slice-3 `Either ConvictError ()`).
pub type ConvictVerdict {
  ConvictValid
  ConvictInvalid(ConvictError)
}

/// The conviction predicate: a rotation at the tip's own sn revealing the tip's
/// own `cur_keys` (a double-sign of one commitment). Ordered checks (same as the
/// Slice-3 Haskell `convictPredicate`): (1) establishment gate — `rot` / same
/// AID / same `native_sn`; (2) same reveal — `k` equals `cur_keys`;
/// (3) controller attribution over `cur_threshold`; (4) witnessed anti-fork gate
/// — at least `toad` distinct verifying witness indices (vacuous when
/// `toad = 0`); (5) conflict — divergence on `kt`/`n`/`nt`/`bt` only (the
/// witness set is NOT a conflict axis).
pub fn convict_predicate(
  tip: KeyStateView,
  evidence: EventEvidence,
) -> ConvictVerdict {
  if evidence.t != "rot" {
    ConvictInvalid(CvNotRotation)
  } else if evidence.cesr_aid != tip.cesr_aid {
    ConvictInvalid(CvAidMismatch)
  } else if evidence.native_sn != tip.native_sn {
    ConvictInvalid(CvSeqMismatch)
  } else if evidence.revealed_keys != tip.cur_keys {
    ConvictInvalid(CvRevealMismatch)
  } else if !evaluate(
    tip.cur_threshold,
    list.length(tip.cur_keys),
    verified_positions(tip.cur_keys, evidence.event_bytes, evidence.ctrl_sigs),
  ) {
    ConvictInvalid(CvQuorumUnsatisfied)
  } else if count_receipts(
    tip.witnesses,
    evidence.event_bytes,
    evidence.wit_sigs,
  ) < tip.toad {
    // step 4: witnessed anti-fork gate — the conflicting event must carry at
    // least `toad` verifying witness receipts (toad=0 is the vacuous
    // witnessless tier). Uses the witness receipt count below.
    ConvictInvalid(CvInsufficientReceipts)
  } else if forward_agrees(tip, evidence) {
    ConvictInvalid(CvNoConflict)
  } else {
    ConvictValid
  }
}

/// Whether the evidence agrees with the tip on the forward commitment
/// (`cur_threshold`, `next_keys`, `next_threshold`, `toad`) — agreement
/// everywhere is not a conflict. The witness set is NOT a conflict axis: a KERI
/// rotation restates no `b` (only the `br`/`ba` delta), so
/// `evidence.witnesses` is always `[]` and comparing it to a witnessed tip would
/// phantom-convict the AID's own honest rotation.
fn forward_agrees(tip: KeyStateView, evidence: EventEvidence) -> Bool {
  evidence.cur_threshold == tip.cur_threshold && evidence.next_keys == tip.next_keys && evidence.next_threshold == tip.next_threshold && evidence.toad == tip.toad
}

/// The positions whose `(idx, sig)` verifies with `keys[idx]` over `msg`.
fn verified_positions(
  keys: List<ByteArray>,
  msg: ByteArray,
  sigs: List<(Int, ByteArray)>,
) -> List<Int> {
  list.filter_map(
    sigs,
    fn(pair) {
      let (idx, sig) = pair
      when list.at(keys, idx) is {
        Some(k) ->
          if verify_ed25519_signature(k, msg, sig) {
            Some(idx)
          } else {
            None
          }
        None -> None
      }
    },
  )
}

/// Locate every key's `next_key_digest` in `next_keys`; `None` if any is
/// uncommitted (mirrors the Haskell `traverse (elemIndex ...)` short-circuit).
fn locate_all(
  keys: List<ByteArray>,
  next_keys: List<ByteArray>,
) -> Option<List<Int>> {
  when keys is {
    [] -> Some([])
    [k, ..rest] ->
      when list.index_of(next_keys, next_key_digest(k)) is {
        None -> None
        Some(p) ->
          when locate_all(rest, next_keys) is {
            None -> None
            Some(ps) -> Some([p, ..ps])
          }
      }
  }
}

/// Count distinct indices whose receipt verifies with the tip witness over `msg`.
fn count_receipts(
  witnesses: List<ByteArray>,
  msg: ByteArray,
  wit_sigs: List<(Int, ByteArray)>,
) -> Int {
  list.length(
    list.unique(
      list.filter_map(
        wit_sigs,
        fn(pair) {
          let (idx, sig) = pair
          when list.at(witnesses, idx) is {
            Some(w) ->
              if verify_ed25519_signature(w, msg, sig) {
                Some(idx)
              } else {
                None
              }
            None -> None
          }
        },
      ),
    ),
  )
}
