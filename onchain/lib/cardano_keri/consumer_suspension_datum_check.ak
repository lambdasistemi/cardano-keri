//// The claims of the Lean claimed and suspended checkpoint datums, one function
//// each, over a `SuspensionVector` (the generated vectors module builds the
//// vectors and runs four tests per vector).
////
//// Every expected value is the Lean's, taken from the vector. As for the
//// version 2 vectors, `aiken/cbor.deserialise` stands in for the ledger's parse.

use aiken/builtin
use aiken/cbor
use cardano_keri/checkpoint/datum
use cardano_keri/consumer.{
  Context, DecodedDatum, Environment, PublishedRelease, consumable_holding,
}
use cardano_keri/consumer_checkpoint_datum.{
  CheckpointRecord, decode, decode_anchor, decode_recorded,
}
use cardano_keri/consumer_checkpoint_datum_check.{context_for, holding, params}
use cardano_keri/consumer_identity_bytes as concrete

/// One row of `lean/checkpoint-suspension-datum-vectors.json`.
pub type SuspensionVector {
  datum: ByteArray,
  construction: Option<Data>,
  decoded: Option<(DecodedDatum, CheckpointRecord)>,
  aid: Int,
  now: Int,
  keys: Bool,
  anchors: Bool,
}

fn read(v: SuspensionVector) -> Option<Data> {
  when v.construction is {
    Some(raw) -> Some(raw)
    None -> cbor.deserialise(v.datum)
  }
}

/// A row whose `Data` the generator built serialises back to the row's bytes.
fn reads_back(v: SuspensionVector) -> Bool {
  when v.construction is {
    Some(raw) -> cbor.serialise(raw) == v.datum
    None -> True
  }
}

/// The recorded read returns the row's `decoded`.
pub fn decode_ok(v: SuspensionVector) -> Bool {
  let found = when read(v) is {
    Some(raw) -> decode_recorded(raw)
    None -> None
  }
  reads_back(v) && found == v.decoded
}

fn accepts(
  decoder: fn(PublishedRelease, Data) -> Option<DecodedDatum>,
  v: SuspensionVector,
) -> Bool {
  when read(v) is {
    None -> False
    Some(raw) -> {
      let c: Context = context_for(v.aid)
      consumable_holding(
        concrete.hash,
        concrete.code,
        concrete.key_of,
        decoder,
        c,
        Environment {
          network: c.network,
          release: Some(c.release),
          checkpoint_credential: Some(c.checkpoint_credential),
        },
        params(),
        v.now,
        holding(c, raw),
      )
    }
  }
}

/// The consumer's verdict on keys is the row's.
pub fn keys_ok(v: SuspensionVector) -> Bool {
  accepts(decode, v) == v.keys
}

/// The consumer's verdict on anchored content is the row's.
pub fn anchors_ok(v: SuspensionVector) -> Bool {
  accepts(decode_anchor, v) == v.anchors
}

/// What the scripts read of an accepted datum, written back, is the datum the
/// Lean wrote, byte for byte, and the narrower read of the change policy finds
/// the same live record, and the sequence number and digest of a suspension
/// alone.
pub fn rewrite_ok(v: SuspensionVector) -> Bool {
  expect Some(raw) = read(v)
  let (facts, recorded) = datum.read_recorded(raw)
  let written = when recorded is {
    datum.NoRecord -> datum.write(facts)
    datum.ClaimRecorded(claim) ->
      datum.write_suspension(datum.CheckpointClaimed { live: facts, claim })
    datum.RotationRecorded(rotation) ->
      datum.write_suspension(
        datum.CheckpointSuspended { live: facts, rotation },
      )
  }
  let (live, sn, digest) = datum.read_advance(raw)
  let narrower = when recorded is {
    datum.NoRecord -> sn == -1
    datum.ClaimRecorded(_) -> sn == -1 && digest == ""
    datum.RotationRecorded(rotation) ->
      sn == rotation.sn && digest == rotation.digest
  }
  cbor.serialise(written) == v.datum && live == facts && narrower
}

/// The scripts' full read of the row's datum: it returns, whatever facts come back, for every datum `read_recorded`
/// returns for, so a test that expects it to fail asserts the reader's own refusal.
pub fn full_read(v: SuspensionVector) -> Bool {
  expect Some(raw) = read(v)
  let (facts, _) = datum.read_recorded(raw)
  let returned: Data = facts
  builtin.equals_data(returned, returned)
}

/// The row's datum read again with one natural of its live record replaced; a negative argument replaces, zero keeps.
fn read_with_live(
  v: SuspensionVector,
  new_sn: Int,
  new_epoch: Int,
  new_born_at: Int,
) -> Bool {
  expect Some(raw) = read(v)
  let (facts, recorded) = datum.read_recorded(raw)
  expect  
      datum.CheckpointLive {
        aid,
        sn,
        epoch,
        poisoned,
        frozen,
        born_at,
        refund_to,
        topped_up,
        keys,
      }
    = facts
  let live = datum.CheckpointLive {
    aid,
    sn: replaced(sn, new_sn),
    epoch: replaced(epoch, new_epoch),
    poisoned,
    frozen,
    born_at: replaced(born_at, new_born_at),
    refund_to,
    topped_up,
    keys,
  }
  let form = when recorded is {
    datum.ClaimRecorded(claim) -> datum.CheckpointClaimed { live, claim }
    datum.RotationRecorded(rotation) ->
      datum.CheckpointSuspended { live, rotation }
    datum.NoRecord -> fail @"the row records nothing"
  }
  expect (datum.CheckpointLive { .. }, _) = datum.read_recorded(
    datum.write_suspension(form),
  )
  True
}

fn replaced(kept: Int, new: Int) -> Int {
  if new < 0 {
    new
  } else {
    kept
  }
}

/// The row's datum read again with a negative live sequence number.
pub fn full_read_negative_sn(v: SuspensionVector) -> Bool {
  read_with_live(v, -1, 0, 0)
}

/// The row's datum read again with a negative live epoch.
pub fn full_read_negative_epoch(v: SuspensionVector) -> Bool {
  read_with_live(v, 0, -1, 0)
}

/// The row's datum read again with a negative birth slot.
pub fn full_read_negative_born_at(v: SuspensionVector) -> Bool {
  read_with_live(v, 0, 0, -1)
}

/// The rebuilt datum with nothing replaced is read: the control of the three reads above.
pub fn full_read_rebuilt(v: SuspensionVector) -> Bool {
  read_with_live(v, 0, 0, 0)
}
