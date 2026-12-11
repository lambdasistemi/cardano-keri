//// The size bound of a signed establishment event: 2,048 bytes, on every layer a deployed validator reaches.
////
//// Sizes 1 to 2,048 pass the size check; 0 and 2,049 are refused with the length error. The Aiken decoder must give, on
//// every case the off-chain generator wrote, the verdict the Haskell decoder gave. The binders of registration, advance
//// and enforcement are driven with an honest event padded through its anchor to the size under test, so that a refusal at
//// 2,049 is the size guard and an acceptance at 1,025 and 2,048 is the guard moved.

use aiken/builtin
use aiken/collection/list
use aiken/primitive/bytearray
use cardano_keri/checkpoint/advance.{
  AEEventNotCanonical, AdvanceEventInvalid, AdvanceEventValid,
  event_binding as advance_binding,
}
use cardano_keri/checkpoint/advance_vectors as adv
use cardano_keri/checkpoint/enforcement.{
  EE0EventBytesLength, EnforcementBindingInvalid, EnforcementEvidence,
  bind_enforcement_evidence,
}
use cardano_keri/checkpoint/enforcement_vectors as enf
use cardano_keri/checkpoint/event_bound.{max_event_size}
use cardano_keri/checkpoint/event_decoder.{
  DecodeErr, DecodeOk, DecodedEstablishmentEvent, ErrFieldOrder, ErrFraming,
  ErrLengthBound, ErrTrailing, ErrUnsupportedType, ErrValueShape,
  ErrVersionPrefix, ErrVersionSize, EventDecodeVerdict,
  decode_establishment_event,
}
use cardano_keri/checkpoint/multi_chunk_vectors as vec
use cardano_keri/checkpoint/padded_event.{extended, padded}
use cardano_keri/checkpoint/registration.{
  R6EventNotCanonical, RegistrationInvalid, RegistrationValid,
  event_binding as registration_binding,
}
use cardano_keri/checkpoint/registration_vectors as reg
use cardano_keri/checkpoint/spelling_fixture

// ---------------------------------------------------------------------
// the constant
// ---------------------------------------------------------------------

test the_bound_is_two_chunks() {
  max_event_size == 2048
}

// ---------------------------------------------------------------------
// the decoder agrees with the Haskell decoder on every generated case
// ---------------------------------------------------------------------

/// A verdict as the generator spells it: the index of the refusal in one byte, or `ff` and the protected spellings of
/// the event.
fn projection(verdict: EventDecodeVerdict) -> ByteArray {
  when verdict is {
    DecodeErr(e) -> bytearray.from_int_big_endian(error_index(e), 1)
    DecodeOk(DecodedEstablishmentEvent { said, aid, seq, anchor, .. }) ->
      list.foldl(
        anchor,
        bytearray.concat(
          bytearray.concat(bytearray.concat(#"ff", said), aid),
          seq,
        ),
        fn(item, acc) { bytearray.concat(acc, item.bytes) },
      )
  }
}

fn error_index(e: event_decoder.EventDecodeError) -> Int {
  when e is {
    ErrLengthBound -> 0
    ErrVersionPrefix -> 1
    ErrVersionSize -> 2
    ErrFraming -> 3
    ErrFieldOrder -> 4
    ErrValueShape -> 5
    ErrUnsupportedType -> 6
    ErrTrailing -> 7
  }
}

test decoder_agrees_with_the_generated_verdicts() {
  list.all(
    vec.decoder_cases,
    fn(c) { projection(decode_establishment_event(c.bytes)) == c.expected },
  )
}

/// The cases name the boundaries: without them the parity test above would pass over an empty list.
test decoder_cases_include_the_boundaries() {
  let sizes = list.map(vec.decoder_cases, fn(c) { bytearray.length(c.bytes) })
  list.has(sizes, 0) && list.has(sizes, 1052) && list.has(sizes, 1050) && list.has(
    sizes,
    1181,
  ) && list.has(sizes, 2048) && list.has(sizes, 2049)
}

test decoder_accepts_two_thousand_forty_eight_bytes() {
  expect Some(c) = list.find(
    vec.decoder_cases,
    fn(c) { bytearray.length(c.bytes) == 2048 },
  )
  when decode_establishment_event(c.bytes) is {
    DecodeOk(_) -> True
    DecodeErr(_) -> False
  }
}

test decoder_refuses_two_thousand_forty_nine_bytes_with_the_length_error() {
  expect Some(c) = list.find(
    vec.decoder_cases,
    fn(c) { bytearray.length(c.bytes) == 2049 },
  )
  decode_establishment_event(c.bytes) == DecodeErr(ErrLengthBound)
}

test decoder_refuses_nothing_with_the_length_error() {
  decode_establishment_event(#"") == DecodeErr(ErrLengthBound)
}

test decoder_decodes_the_real_inceptions() {
  when decode_establishment_event(vec.group.event) is {
    DecodeOk(e) -> e.aid == builtin.slice_bytearray(91, 44, vec.group.event)
    DecodeErr(_) -> False
  } && when decode_establishment_event(vec.gleif.event) is {
    DecodeOk(e) -> e.aid == builtin.slice_bytearray(91, 44, vec.gleif.event)
    DecodeErr(_) -> False
  }
}

// ---------------------------------------------------------------------
// the binders
// ---------------------------------------------------------------------

fn registration_at(size: Int) -> registration.RegistrationVerdict {
  registration_binding(
    reg.pos_witnessed_datum,
    spelling_fixture.of_view(reg.pos_witnessed_datum),
    registration.RegistrationEvidence {
      ..reg.pos_witnessed_evidence,
      event_bytes: padded(reg.pos_witnessed_evidence.event_bytes, size),
    },
  )
}

fn advance_at(size: Int) -> advance.AdvanceEventVerdict {
  advance_binding(
    adv.pos_adv_wit_2key_created,
    spelling_fixture.of_view(adv.pos_adv_wit_2key_created),
    advance.AdvanceEvidence {
      ..adv.pos_adv_wit_2key_evidence,
      event_bytes: padded(adv.pos_adv_wit_2key_evidence.event_bytes, size),
    },
  )
}

fn enforcement_at(size: Int) -> enforcement.EnforcementBindingVerdict {
  let raw = enf.fork_convict_wire.event_bytes
  bind_enforcement_evidence(
    enf.fork_convict_tip.cesr_aid,
    EnforcementEvidence {
      ..enf.fork_convict_wire,
      event_bytes: extended(raw, size),
    },
  )
}

test registration_binding_accepts_sizes_up_to_the_bound() {
  registration_at(1025) == RegistrationValid && registration_at(1500) == RegistrationValid && registration_at(
    2048,
  ) == RegistrationValid
}

test registration_binding_refuses_above_the_bound() {
  registration_at(2049) == RegistrationInvalid(R6EventNotCanonical)
}

test advance_binding_accepts_sizes_up_to_the_bound() {
  advance_at(1025) == AdvanceEventValid && advance_at(1500) == AdvanceEventValid && advance_at(
    2048,
  ) == AdvanceEventValid
}

test advance_binding_refuses_above_the_bound() {
  advance_at(2049) == AdvanceEventInvalid(AEEventNotCanonical)
}

/// The padded bytes are not the signed event, so the binder stops later than the length: any verdict but the length one
/// shows that the size guard let the event through.
test enforcement_binding_passes_the_size_guard_up_to_the_bound() {
  enforcement_at(1025) != EnforcementBindingInvalid(EE0EventBytesLength) && enforcement_at(
    2048,
  ) != EnforcementBindingInvalid(EE0EventBytesLength)
}

test enforcement_binding_refuses_above_the_bound_with_the_length_error() {
  enforcement_at(2049) == EnforcementBindingInvalid(EE0EventBytesLength)
}

test binders_refuse_the_empty_event() {
  bind_enforcement_evidence(
    enf.fork_convict_tip.cesr_aid,
    EnforcementEvidence { ..enf.fork_convict_wire, event_bytes: #"" },
  ) == EnforcementBindingInvalid(EE0EventBytesLength)
}
