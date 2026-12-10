//// The lookup measured by cardano-keri#699: a script that finds the registry record among the transaction's
//// reference inputs by its marker token and reads fields of its datum.
////
//// The record's fields are those the generic shape names (the registry identity, the state script hash and the
//// application policy) and two more (the seed reference and the checkpoint policy), so that the datum is no smaller
//// than the real record. Not a shipped validator.

use aiken/builtin
use aiken/collection/list
use cardano/address
use cardano/assets.{AssetName, PolicyId, quantity_of}
use cardano/transaction.{InlineDatum, Input, Output, OutputReference}

pub type Identity {
  state_policy: ByteArray,
  name: ByteArray,
}

pub type Record {
  identity: Identity,
  state_script_hash: ByteArray,
  application_policy: ByteArray,
  seed: OutputReference,
  checkpoint_policy: ByteArray,
}

/// What the withdrawal is asked: the marker to find, the two fields it must read and match, and whether to scan the
/// whole list (the upper bound, whatever position the record has) or stop at the first holder of the marker.
pub type Lookup {
  marker_policy: PolicyId,
  marker_name: AssetName,
  state_script_hash: ByteArray,
  application_policy: ByteArray,
  scan_all: Bool,
}

pub fn holds_marker(input: Input, policy: PolicyId, name: AssetName) -> Bool {
  quantity_of(input.output.value, policy, name) == 1
}

/// The first reference input holding the marker, or, with `scan_all`, the first of those found after a pass over every
/// reference input.
pub fn marked(
  inputs: List<Input>,
  policy: PolicyId,
  name: AssetName,
  scan_all: Bool,
) -> Option<Input> {
  if scan_all {
    when
      list.filter(inputs, fn(input) { holds_marker(input, policy, name) })
    is {
      [] -> None
      [found, ..] -> Some(found)
    }
  } else {
    list.find(inputs, fn(input) { holds_marker(input, policy, name) })
  }
}

/// The record the marked reference input carries inline, decoded whole.
pub fn record_of(
  inputs: List<Input>,
  policy: PolicyId,
  name: AssetName,
  scan_all: Bool,
) -> Option<Record> {
  when marked(inputs, policy, name, scan_all) is {
    None -> None
    Some(input) ->
      when input.output.datum is {
        InlineDatum(data) -> {
          expect record: Record = data
          Some(record)
        }
        _ -> None
      }
  }
}

/// The lookup: the record is found by its marker and its state script hash and application policy are the asked ones.
pub fn reads(inputs: List<Input>, lookup: Lookup) -> Bool {
  when
    record_of(inputs, lookup.marker_policy, lookup.marker_name, lookup.scan_all)
  is {
    None -> False
    Some(record) ->
      record.state_script_hash == lookup.state_script_hash && record.application_policy == lookup.application_policy
  }
}

// ---------------------------------------------------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------------------------------------------------

const marker_policy: PolicyId =
  #"aa00000000000000000000000000000000000000000000000000aa00"

const marker_name: AssetName = "registry-record"

const state_hash: ByteArray =
  #"11111111111111111111111111111111111111111111111111111111"

const application: ByteArray =
  #"22222222222222222222222222222222222222222222222222222222"

fn record() -> Record {
  Record {
    identity: Identity {
      state_policy: state_hash,
      name: #"3333333333333333333333333333333333333333333333333333333333333333",
    },
    state_script_hash: state_hash,
    application_policy: application,
    seed: OutputReference {
      transaction_id: #"4444444444444444444444444444444444444444444444444444444444444444",
      output_index: 1,
    },
    checkpoint_policy: #"55555555555555555555555555555555555555555555555555555555",
  }
}

fn input_with(
  value: assets.Value,
  datum: transaction.Datum,
  index: Int,
) -> Input {
  Input {
    output_reference: OutputReference {
      transaction_id: #"0000000000000000000000000000000000000000000000000000000000000000",
      output_index: index,
    },
    output: Output {
      address: address.from_verification_key(
        #"66666666666666666666666666666666666666666666666666666666",
      ),
      value,
      datum,
      reference_script: None,
    },
  }
}

fn plain(index: Int) -> Input {
  input_with(assets.from_lovelace(2_000_000), transaction.NoDatum, index)
}

fn marked_input(quantity: Int, datum: transaction.Datum, index: Int) -> Input {
  input_with(
    assets.add(
      assets.from_lovelace(2_000_000),
      marker_policy,
      marker_name,
      quantity,
    ),
    datum,
    index,
  )
}

fn asked(scan_all: Bool) -> Lookup {
  Lookup {
    marker_policy,
    marker_name,
    state_script_hash: state_hash,
    application_policy: application,
    scan_all,
  }
}

fn inline_record() -> transaction.Datum {
  InlineDatum(record())
}

test finds_the_record_by_its_marker_at_any_position() {
  let record_input = marked_input(1, inline_record(), 9)
  and {
    reads([record_input, plain(1), plain(2), plain(3)], asked(False)),
    reads([plain(1), record_input, plain(2), plain(3)], asked(False)),
    reads([plain(1), plain(2), plain(3), record_input], asked(False)),
    reads([plain(1), plain(2), plain(3), record_input], asked(True)),
  }
}

test refuses_a_list_without_the_marker() {
  !reads([plain(1), plain(2), plain(3)], asked(False)) && !reads(
    [],
    asked(True),
  )
}

test refuses_a_marker_of_another_quantity() {
  !reads([plain(1), marked_input(2, inline_record(), 2)], asked(False))
}

test refuses_a_record_without_an_inline_datum() {
  !reads([plain(1), marked_input(1, transaction.NoDatum, 2)], asked(False))
}

test refuses_the_other_field_values() {
  let record_input = marked_input(1, inline_record(), 9)
  let wrong_state = Lookup { ..asked(False), state_script_hash: application }
  let wrong_application = Lookup {
    ..asked(False),
    application_policy: state_hash,
  }
  !reads([record_input], wrong_state) && !reads(
    [record_input],
    wrong_application,
  )
}

test the_marker_of_another_name_is_not_the_record() {
  let other = input_with(
    assets.add(
      assets.from_lovelace(2_000_000),
      marker_policy,
      "other-record",
      1,
    ),
    inline_record(),
    3,
  )
  !reads([other, plain(1)], asked(False))
}

test a_datum_of_another_shape_fails_the_decoding() fail {
  let wrong = InlineDatum(builtin.i_data(7))
  reads([marked_input(1, wrong, 2)], asked(False))
}
