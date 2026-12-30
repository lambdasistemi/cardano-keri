//// The repayment datum (#757): its wire form is the one the fixture spells
//// byte for byte, and no other datum of the project reads it.

use cardano/address.{from_verification_key}
use cardano/transaction.{DatumHash, InlineDatum, Output, OutputReference}
use cardano_keri/application/held.{held_datum}
use cardano_keri/application/repayment.{repayment_datum, repays}
use cardano_keri/checkpoint/datum.{CheckpointLive}
use cardano_keri/testing/repayment_fixture.{pays_naming, pays_plain}

fn ref() -> OutputReference {
  OutputReference {
    transaction_id: #"000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
    output_index: 7,
  }
}

fn other_ref() -> OutputReference {
  OutputReference { ..ref(), output_index: 8 }
}

fn key() -> ByteArray {
  #"61616161616161616161616161616161616161616161616161616161"
}

test the_repayment_datum_is_the_spelled_wire_form() {
  repayment_datum(ref()) == repayment_fixture.repays(ref())
}

test the_repayment_datum_names_one_reference() {
  repayment_datum(ref()) != repayment_datum(other_ref())
}

test an_output_repays_the_reference_its_datum_names() {
  let output = pays_naming(from_verification_key(key()), 5, ref())
  repays(output, ref()) && !repays(output, other_ref())
}

test an_output_without_a_datum_repays_nothing() {
  !repays(pays_plain(from_verification_key(key()), 5), ref())
}

test a_datum_hash_repays_nothing() {
  let output = Output {
    ..pays_plain(from_verification_key(key()), 5),
    datum: DatumHash(#"00"),
  }
  !repays(output, ref())
}

test a_repayment_datum_is_no_checkpoint_datum() fail {
  expect CheckpointLive { aid, .. } = datum.read(repayment_datum(ref()))
  aid == aid
}

test a_repayment_datum_is_no_convicted_datum() {
  datum.convicted_aid(repayment_datum(ref())) == None
}

test a_repayment_datum_is_no_held_record() {
  held_datum(pays_naming(from_verification_key(key()), 5, ref())) == None
}

test a_checkpoint_datum_repays_nothing() {
  let output = Output {
    ..pays_plain(from_verification_key(key()), 5),
    datum: InlineDatum(
      datum.write(datum.CheckpointConvicted { aid: "aid", sn: 0, epoch: 0 }),
    ),
  }
  !repays(output, ref())
}
