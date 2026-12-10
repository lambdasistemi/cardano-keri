//// The own-digest proof of an inception: the event's `d` is the blake3 of the event with `d` blanked, and with `i`
//// blanked as well when the identifier is itself a digest (keripy's dressing); the payload of `i` is the claimed raw
//// identifier.
////
//// It reads the two places the keripy layout fixes, `d` at byte 40 and `i` at byte 91, after comparing the bytes around
//// them with the canonical text: the version string, the type and the separators up to the value of `s`, which is a
//// string or a JSON number (keripy admits both; A-011), so the first byte of the value is not fixed. It proves exactly the statement the
//// proof token carries; the registration binder, which requires the same bytes to be the canonical inception of the
//// datum, is what ties every other field.
////
//// An event of at most 1,024 bytes is one chunk, hashed in the transaction (`proven`). An event up to `max_event_size`
//// is hashed in chunks of 1,024 bytes by the chunk-certificate scheme (`multi_chunk_proven`): the digest preimage is cut here, each
//// chunk's chaining value is claimed and bound to a certificate token, and the claimed values combine to the digest.

use aiken/builtin
use aiken/collection/list
use aiken/primitive/bytearray
use cardano/assets.{PolicyId, quantity_of}
use cardano/transaction.{Transaction}
use cardano_keri/blake3_stream.{root_from_chunks, single_root}
use cardano_keri/checkpoint/event_bound.{max_event_size}
use cardano_keri/checkpoint/qualified.{digest_payload, identifier_payload}
use cardano_keri/checkpoint/registration.{hex6}
use cardano_keri/chunk_certificate_name.{chunk_certificate_name}

const dress: ByteArray = "############################################"

/// The size of one BLAKE3 chunk: the largest event proved inline, and the width of the pieces a larger one is cut into.
pub const chunk_size: Int = 1024

/// The layout of an inception of at most `limit` bytes whose identifier has the claimed payload: the preimage of its own
/// digest and the digest it states.
fn dressed(
  input_bytes: ByteArray,
  cesr_aid: ByteArray,
  limit: Int,
) -> Option<(ByteArray, ByteArray)> {
  let size = bytearray.length(input_bytes)
  if size >= 142 && size <= limit && builtin.slice_bytearray(0, 40, input_bytes) == bytearray.concat(
    bytearray.concat("{\"v\":\"KERI10JSON", hex6(size)),
    "_\",\"t\":\"icp\",\"d\":\"",
  ) && builtin.slice_bytearray(84, 7, input_bytes) == "\",\"i\":\"" && builtin.slice_bytearray(
    135,
    6,
    input_bytes,
  ) == "\",\"s\":" {
    let said = builtin.slice_bytearray(40, 44, input_bytes)
    let aid = builtin.slice_bytearray(91, 44, input_bytes)
    when (digest_payload(said), identifier_payload(aid)) is {
      (Some(digest), Some(payload)) -> {
        let first = bytearray.at(aid, 0)
        let digest_identifier = aid == said || first >= 69 && first <= 73
        let blank_d = bytearray.concat(
          bytearray.concat(builtin.slice_bytearray(0, 40, input_bytes), dress),
          bytearray.drop(input_bytes, 84),
        )
        let preimage = if digest_identifier {
          bytearray.concat(
            bytearray.concat(builtin.slice_bytearray(0, 91, blank_d), dress),
            bytearray.drop(blank_d, 135),
          )
        } else {
          blank_d
        }
        if payload == cesr_aid {
          Some((preimage, digest))
        } else {
          None
        }
      }
      _ -> None
    }
  } else {
    None
  }
}

/// An inception of at most 1,024 bytes: one chunk, hashed here.
pub fn proven(input_bytes: ByteArray, cesr_aid: ByteArray) -> Bool {
  when dressed(input_bytes, cesr_aid, chunk_size) is {
    Some((preimage, digest)) -> single_root(preimage) == digest
    None -> False
  }
}

/// A certificate for the chunk of `preimage` at `index` with the claimed `value`: a token of the certificate policy,
/// named by the computation, in a reference input or burned in this transaction.
fn certificate_present(
  certificate_policy: PolicyId,
  name: ByteArray,
  tx: Transaction,
) -> Bool {
  quantity_of(tx.mint, certificate_policy, name) < 0 || list.any(
    tx.reference_inputs,
    fn(input) { quantity_of(input.output.value, certificate_policy, name) >= 1 },
  )
}

/// Every claimed value, in the order of the chunks, is a 32-byte value with a certificate for its (index, chunk).
fn certified(
  preimage: ByteArray,
  values: List<ByteArray>,
  index: Int,
  certificate_policy: PolicyId,
  tx: Transaction,
) -> Bool {
  when values is {
    [] -> True
    [value, ..rest] -> {
      let chunk = builtin.slice_bytearray(
        index * chunk_size,
        chunk_size,
        preimage,
      )
      bytearray.length(value) == 32 && certificate_present(
        certificate_policy,
        chunk_certificate_name(index, chunk, value),
        tx,
      ) && certified(preimage, rest, index + 1, certificate_policy, tx)
    }
  }
}

/// An inception over 1,024 bytes and at most `max_event_size`: the preimage is cut into 1,024-byte chunks here, one claimed
/// value stands for each chunk, each is bound by a certificate to the chunk it is the value of, and the root combined from
/// them is the digest the event states.
pub fn multi_chunk_proven(
  input_bytes: ByteArray,
  cesr_aid: ByteArray,
  values: List<ByteArray>,
  certificate_policy: PolicyId,
  tx: Transaction,
) -> Bool {
  when dressed(input_bytes, cesr_aid, max_event_size) is {
    Some((preimage, digest)) -> {
      let size = bytearray.length(preimage)
      size > chunk_size && list.length(values) == ( size + chunk_size - 1 ) / chunk_size && certified(
        preimage,
        values,
        0,
        certificate_policy,
        tx,
      ) && root_from_chunks(values) == digest
    }
    None -> False
  }
}
