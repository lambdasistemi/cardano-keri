//// The checkpoint datum wire codec: the version 2 datum (Lean
//// `CheckpointDatumV2`) read from and written to Plutus `Data`, and the key
//// state view the event predicates are evaluated over.
////
//// The datum is `Constr 1 [<datum>]`: the outer constructor index is protocol
//// surface and is checked by `read`, which refuses every other index. The
//// pre-rotation commitment is the explicit `(next_keys, next_threshold)` pair
//// — the KERI `n` digest list plus `nt` — so a rotation may reveal any
//// satisfiable subset of the committed digests (KERI partial/reserve
//// rotation) and restate its own current threshold, exactly as the KERI
//// dual-threshold rule allows.

use aiken/builtin
use aiken/collection/list
use aiken/crypto.{blake2b_256}
use aiken/primitive/bytearray
use cardano_keri/checkpoint/qualified
use cardano_keri/checkpoint/threshold.{
  Invalid, Threshold, ThresholdError, Unweighted,
}

// ---------------------------------------------------------
// Types (constructor order + field order frozen against the Lean vectors)
// ---------------------------------------------------------

/// The key state of a checkpoint as the event predicates read it: the AID
/// digest, the key material and the two counters. A reader builds it from a
/// version 2 `Live` datum (`seq` is its `epoch`, `native_sn` its `sn`); it is
/// never written to the chain.
///
/// - `cesr_aid`: external AID binding (KERI `i`)
/// - `cur_keys`: current establishment key digests (KERI `k`), positional
/// - `cur_threshold`: current signing threshold (KERI `kt`)
/// - `next_keys`: pre-rotation next-key digests (KERI `n`), positional
/// - `next_threshold`: pre-rotation next threshold (KERI `nt`)
/// - `witnesses`: current witness verkeys (KERI `b`), positional
/// - `toad`: witness threshold (KERI `bt`); 0 iff no witnesses, else in [1, len]
/// - `seq`: checkpoint counter
/// - `native_sn`: KERI native sequence number `s` of the reflected est. event
pub type KeyStateView {
  cesr_aid: ByteArray,
  cur_keys: List<ByteArray>,
  cur_threshold: Threshold,
  next_keys: List<ByteArray>,
  next_threshold: Threshold,
  witnesses: List<ByteArray>,
  toad: Int,
  seq: Int,
  native_sn: Int,
}

/// The key material of a version 2 checkpoint (Lean `KeyMaterial`): the key
/// fields of the key state view, with the same types, in their own record.
pub type KeyMaterial {
  cur_keys: List<ByteArray>,
  cur_threshold: Threshold,
  next_keys: List<ByteArray>,
  next_threshold: Threshold,
  witnesses: List<ByteArray>,
  toad: Int,
}

/// The version 2 checkpoint datum (Lean `CheckpointDatumV2`).
pub type CheckpointDatumV2 {
  CheckpointLive {
    aid: ByteArray,
    sn: Int,
    epoch: Int,
    poisoned: Bool,
    frozen: Bool,
    born_at: Int,
    refund_to: ByteArray,
    /// The top-up mark (Lean `Live.toppedUp`): set by a top-up, cleared by
    /// every rotation, kept by poison and freeze. Field 7, a Plutus Boolean.
    topped_up: Bool,
    keys: KeyMaterial,
  }
  /// Three fields, no key material: no step reads the keys of a convicted
  /// checkpoint and its output holds the fixed minimum ADA (Lean
  /// `checkpointConvictedSizeBound`).
  CheckpointConvicted { aid: ByteArray, sn: Int, epoch: Int }
}

/// Read the version 2 datum out of an inline datum. The outer constructor must
/// be index 1 with exactly one field, the datum; any other constructor index
/// (the retired layout was index 0) aborts, as does a field that is not a
/// `CheckpointDatumV2`. Callers `expect` a datum, so a refusal is a failed
/// validation.
pub fn read(data: Data) -> CheckpointDatumV2 {
  let Pair(tag, fields) = builtin.un_constr_data(data)
  expect tag == 1
  expect [inner] = fields
  expect datum: CheckpointDatumV2 = inner
  datum
}

/// Write a version 2 datum as an inline datum: `Constr 1 [<datum>]`.
pub fn write(datum: CheckpointDatumV2) -> Data {
  let inner: Data = datum
  builtin.constr_data(1, [inner])
}

// ---------------------------------------------------------
// Claimed and suspended checkpoints
// ---------------------------------------------------------

/// The claim a claimed checkpoint carries (Lean `Claim`): who claimed, the sequence number and digest of the claimed
/// rotation, the exclusive upper validity bound of the claim in POSIX milliseconds and the stake it posted.
pub type SuspensionClaim {
  suspender: ByteArray,
  sn: Int,
  digest: ByteArray,
  opened_at: Int,
  stake: Int,
}

/// The rotation a suspended checkpoint was settled on (Lean `Rotation`).
pub type RecordedRotation {
  sn: Int,
  digest: ByteArray,
}

/// The two forms of the version 3 datum. The live record is the version 2 one.
pub type SuspensionForm {
  CheckpointClaimed { live: CheckpointDatumV2, claim: SuspensionClaim }
  CheckpointSuspended { live: CheckpointDatumV2, rotation: RecordedRotation }
}

/// Write a claimed or suspended datum as an inline datum: `Constr 2 [<form>]`.
pub fn write_suspension(form: SuspensionForm) -> Data {
  let inner: Data = form
  builtin.constr_data(2, [inner])
}

/// What a checkpoint datum records beside its live facts.
pub type Recorded {
  NoRecord
  ClaimRecorded(SuspensionClaim)
  RotationRecorded(RecordedRotation)
}

/// Read any checkpoint datum: the version 2 datum, or a version 3 datum whose record is live. Every other datum
/// aborts, as in `read`; so does a version 3 datum with a negative sequence number, epoch, birth slot, opening time or
/// stake, which no step writes (the Lean layout holds them as naturals). Only the scripts that act on a claimed or suspended checkpoint read through this; the others
/// keep `read` and so refuse both forms.
pub fn read_recorded(data: Data) -> (CheckpointDatumV2, Recorded) {
  let Pair(tag, fields) = builtin.un_constr_data(data)
  if tag == 1 {
    (read(data), NoRecord)
  } else {
    expect tag == 2
    expect [inner] = fields
    expect form: SuspensionForm = inner
    let (live, recorded) = when form is {
      CheckpointClaimed { live, claim } -> {
        expect claim.sn >= 0 && claim.opened_at >= 0 && claim.stake >= 0
        (live, ClaimRecorded(claim))
      }
      CheckpointSuspended { live, rotation } -> {
        expect rotation.sn >= 0
        (live, RotationRecorded(rotation))
      }
    }
    expect CheckpointLive { sn, epoch, born_at, .. } = live
    expect sn >= 0 && epoch >= 0 && born_at >= 0
    (live, recorded)
  }
}

/// The live record of a datum with nothing recorded, a claimed one or a suspended one, with the sequence number and digest an advance is held
/// to: those a suspension was settled on. An advance to that number must have that event. With nothing recorded, and under a claim, there is
/// no such rotation and they are -1 and empty: a claim records the rotation it claims, and no advance is held to it. A claim's fields are
/// not read.
pub fn read_advance(data: Data) -> (CheckpointDatumV2, Int, ByteArray) {
  let Pair(tag, fields) = builtin.un_constr_data(data)
  expect [inner] = fields
  let (live_data, sn, digest) = if tag == 1 {
    (inner, -1, "")
  } else {
    expect tag == 2
    let Pair(form, parts) = builtin.un_constr_data(inner)
    expect [live_data, record_data] = parts
    if form == 0 {
      (live_data, -1, "")
    } else {
      expect form == 1
      let rotation = builtin.snd_pair(builtin.un_constr_data(record_data))
      (
        live_data,
        builtin.un_i_data(builtin.head_list(rotation)),
        builtin.un_b_data(builtin.head_list(builtin.tail_list(rotation))),
      )
    }
  }
  expect live: CheckpointDatumV2 = live_data
  (live, sn, digest)
}

// ---------------------------------------------------------
// Well-formedness (spec rule 14)
// ---------------------------------------------------------

/// A well-formedness rejection reason (mirrors the
/// Haskell `DatumError`).
pub type DatumError {
  /// `cesr_aid` is not exactly 32 bytes.
  CesrAidWidth
  /// The current key set/threshold failed the F18 `well_formed` predicate.
  ThresholdIllFormed(ThresholdError)
  /// The pre-rotation `(next_keys, next_threshold)` pair failed the same
  /// F18 `well_formed` predicate.
  NextIllFormed(ThresholdError)
  /// A current key is not a qualified verification key (44 characters, code `B` or `D`).
  KeyNotQualified
  /// A witness verkey is not exactly 32 bytes.
  WitnessWidth
  /// The witness set has a duplicate verkey.
  DuplicateWitness
  /// `toad` violates the KERI `bt` rule: `toad == 0` iff `witnesses` is
  /// empty, else `1 <= toad <= len(witnesses)` (rule 14).
  ToadRange
  /// A version 2 `sn` is negative.
  NegativeSn
  /// A version 2 `epoch` is negative.
  NegativeEpoch
  /// A version 2 `born_at` is negative.
  NegativeBornAt
}

/// The datum well-formedness verdict. `DatumValid` ≙ `Right ()`,
/// `DatumInvalid(e)` ≙ `Left e` (mirrors the Slice-3
/// `Either DatumError ()`).
pub type DatumVerdict {
  DatumValid
  DatumInvalid(DatumError)
}

/// Well-formedness of a key state view. Pins the fixed-width primitive domain
/// (`cesr_aid` exactly 32 bytes) and delegates the key material to
/// `key_material_verdict`. Nothing malformed can serialize past it.
pub fn key_state_well_formed(d: KeyStateView) -> DatumVerdict {
  if bytearray.length(d.cesr_aid) != 32 {
    DatumInvalid(CesrAidWidth)
  } else {
    key_material_verdict(
      d.cur_keys,
      d.cur_threshold,
      d.next_keys,
      d.next_threshold,
      d.witnesses,
      d.toad,
    )
  }
}

/// Well-formedness of the key state an inception declares: the same rules, and a next declaration that is either a
/// non-empty set with a well-formed threshold or the empty set with threshold zero. An inception and a rotation
/// declare alike (`key_state_after_rotation_well_formed`); the general write-time rule is `key_state_well_formed`.
pub fn key_state_inception_well_formed(d: KeyStateView) -> DatumVerdict {
  if bytearray.length(d.cesr_aid) != 32 {
    DatumInvalid(CesrAidWidth)
  } else {
    key_material_declaration_verdict(
      d.cur_keys,
      d.cur_threshold,
      d.next_keys,
      d.next_threshold,
      d.witnesses,
      d.toad,
    )
  }
}

/// Well-formedness of the key state a rotation creates: the declaration rule of an inception, as the model's
/// `rotationValid` gives the next declaration of a rotation the same rule (`Threshold.fitsNextKeys`): a threshold
/// covering at most as many positions as the commitments, each clause and each group reaching one; or no next keys
/// with threshold zero, the abandonment keripy persists. A rotation declaring fewer weights than commitments creates a
/// state that can authorize no later rotation (the signing rule needs the weights to number exactly the keys); keripy
/// persists it and refuses more weights than commitments. The current rule keeps the exact width it is signed at.
pub fn key_state_after_rotation_well_formed(d: KeyStateView) -> DatumVerdict {
  key_state_inception_well_formed(d)
}

/// Write-time validity of a version 2 datum (the Lean leaves it to the
/// writer): the numbers it carries are non-negative and its key material is
/// the version 1 key material rule. No rule on `aid` or `refund_to`.
pub fn datum_v2_well_formed(d: CheckpointDatumV2) -> DatumVerdict {
  when d is {
    CheckpointLive { sn, epoch, born_at, keys, .. } ->
      if sn < 0 {
        DatumInvalid(NegativeSn)
      } else if epoch < 0 {
        DatumInvalid(NegativeEpoch)
      } else if born_at < 0 {
        DatumInvalid(NegativeBornAt)
      } else {
        keys_verdict(keys)
      }
    CheckpointConvicted { sn, epoch, .. } ->
      if sn < 0 {
        DatumInvalid(NegativeSn)
      } else if epoch < 0 {
        DatumInvalid(NegativeEpoch)
      } else {
        DatumValid
      }
  }
}

/// Write-time validity of the version 2 datum an inception writes: `datum_v2_well_formed` with the inception's next
/// declaration.
pub fn datum_v2_inception_well_formed(d: CheckpointDatumV2) -> DatumVerdict {
  when d is {
    CheckpointLive { sn, epoch, born_at, keys, .. } ->
      if sn < 0 {
        DatumInvalid(NegativeSn)
      } else if epoch < 0 {
        DatumInvalid(NegativeEpoch)
      } else if born_at < 0 {
        DatumInvalid(NegativeBornAt)
      } else {
        when qualified.key_payloads(keys.cur_keys) is {
          None -> DatumInvalid(KeyNotQualified)
          Some(raw_keys) ->
            key_material_declaration_verdict(
              raw_keys,
              keys.cur_threshold,
              keys.next_keys,
              keys.next_threshold,
              keys.witnesses,
              keys.toad,
            )
        }
      }
    CheckpointConvicted { .. } -> datum_v2_well_formed(d)
  }
}

fn keys_verdict(k: KeyMaterial) -> DatumVerdict {
  when qualified.key_payloads(k.cur_keys) is {
    None -> DatumInvalid(KeyNotQualified)
    Some(raw_keys) ->
      key_material_verdict(
        raw_keys,
        k.cur_threshold,
        k.next_keys,
        k.next_threshold,
        k.witnesses,
        k.toad,
      )
  }
}

/// The key material of an inception: the empty next set with threshold zero is a declaration of no next keys, any other
/// next pair by `threshold.next_declaration_well_formed`.
fn key_material_declaration_verdict(
  cur_keys: List<ByteArray>,
  cur_threshold: Threshold,
  next_keys: List<ByteArray>,
  next_threshold: Threshold,
  witnesses: List<ByteArray>,
  toad: Int,
) -> DatumVerdict {
  let current = threshold.well_formed(cur_keys, cur_threshold)
  when current is {
    Invalid(e) -> DatumInvalid(ThresholdIllFormed(e))
    _ ->
      if next_keys == [] && next_threshold == Unweighted(0) {
        witnesses_verdict(witnesses, toad)
      } else {
        when
          threshold.next_declaration_well_formed(next_keys, next_threshold)
        is {
          Invalid(e) -> DatumInvalid(NextIllFormed(e))
          _ -> witnesses_verdict(witnesses, toad)
        }
      }
  }
}

/// The current and next key-set + threshold F18 checks (the Slice-5
/// `well_formed`), then the rule-14 witness/`toad` constraints: witness
/// verkeys exactly 32 bytes, no duplicates.
fn key_material_verdict(
  cur_keys: List<ByteArray>,
  cur_threshold: Threshold,
  next_keys: List<ByteArray>,
  next_threshold: Threshold,
  witnesses: List<ByteArray>,
  toad: Int,
) -> DatumVerdict {
  when threshold.well_formed(cur_keys, cur_threshold) is {
    Invalid(e) -> DatumInvalid(ThresholdIllFormed(e))
    _ ->
      when threshold.well_formed(next_keys, next_threshold) is {
        Invalid(e) -> DatumInvalid(NextIllFormed(e))
        _ -> witnesses_verdict(witnesses, toad)
      }
  }
}

// Rule 14: witness verkeys exactly 32 bytes, no duplicates, `toad` in range.
fn witnesses_verdict(witnesses: List<ByteArray>, toad: Int) -> DatumVerdict {
  if !list.all(witnesses, fn(w) { bytearray.length(w) == 32 }) {
    DatumInvalid(WitnessWidth)
  } else if list.length(list.unique(witnesses)) != list.length(witnesses) {
    DatumInvalid(DuplicateWitness)
  } else if !toad_ok(toad, list.length(witnesses)) {
    DatumInvalid(ToadRange)
  } else {
    DatumValid
  }
}

// KERI bt rule: 0 iff the witness list is empty, else in [1, len].
fn toad_ok(toad: Int, wit_count: Int) -> Bool {
  if wit_count == 0 {
    toad == 0
  } else {
    1 <= toad && toad <= wit_count
  }
}

/// The AID of a convicted checkpoint, read out of an inline datum: none for a
/// live checkpoint and for a datum of another shape, including one that is not
/// a constructor. Unlike `read`, nothing aborts, so a spend can tell a convicted
/// output from any other without failing.
pub fn convicted_aid(data: Data) -> Option<ByteArray> {
  let none: fn() -> Option<ByteArray> = fn() { None }
  let constructor: fn() -> Option<ByteArray> = fn() { convicted_aid_of(data) }
  let read = builtin.choose_data(data, constructor, none, none, none, none)
  read()
}

fn convicted_aid_of(data: Data) -> Option<ByteArray> {
  let Pair(tag, fields) = builtin.un_constr_data(data)
  if tag == 1 {
    when fields is {
      [inner] ->
        if inner is CheckpointConvicted { aid, .. }: CheckpointDatumV2 {
          Some(aid)
        } else {
          None
        }
      _ -> None
    }
  } else {
    None
  }
}
