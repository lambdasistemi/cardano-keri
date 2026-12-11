//// The premint of an event over 1,024 bytes: it cuts the digest preimage into 1,024-byte chunks itself and accepts the
//// claimed chunk values only with a certificate for each, in a reference input or burned in the same transaction.
////
//// Every test drives the REAL `hash_proof.hash_proof.mint` handler on a full `Transaction`. The events are the real
//// 1,050-byte group inception and the 1,181-byte GLEIF Root inception, and two inceptions at the bound (2,048 and 2,049
//// bytes) whose own digests the off-chain generator computed; the chunk values and the certificate names come from that
//// generator, not from the validators under test. The chunks are cut here with a plain slice, not by the premint.

use aiken/builtin
use aiken/collection/list
use aiken/crypto.{blake2b_256}
use aiken/primitive/bytearray
use cage_context.{ada_output, input_at, out_ref, seed_tx_id}
use cardano/address.{from_verification_key}
use cardano/assets.{PolicyId, Value, from_asset, from_lovelace, merge, zero}
use cardano/transaction.{Input, Output, Transaction, placeholder}
use cardano_keri/blake3_stream
use cardano_keri/checkpoint/multi_chunk_vectors as vec
use cardano_keri/checkpoint/registration.{proof_token_name}
use cardano_keri/checkpoint/registration_vectors as rv
use cardano_keri/chunk_certificate_name.{chunk_certificate_name}
use hash_proof.{HashProofRedeemer}

/// The premint's own policy id.
const policy: PolicyId =
  #"4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a"

/// The certificate policy the premint is applied to.
const certificate_policy: PolicyId =
  #"5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c"

/// Another policy: its tokens are not certificates.
const other_policy: PolicyId =
  #"6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d"

fn chunk_at(preimage: ByteArray, index: Int) -> ByteArray {
  builtin.slice_bytearray(index * 1024, 1024, preimage)
}

fn value_at(case: vec.MultiChunkCase, index: Int) -> ByteArray {
  expect Some(value) = list.at(case.values, index)
  value
}

fn certificate_for(case: vec.MultiChunkCase, index: Int) -> ByteArray {
  chunk_certificate_name(
    index,
    chunk_at(case.preimage, index),
    value_at(case, index),
  )
}

fn redeemer_of(case: vec.MultiChunkCase) -> HashProofRedeemer {
  HashProofRedeemer {
    input_bytes: case.event,
    cesr_aid: case.aid,
    values: case.values,
  }
}

fn proof_name(case: vec.MultiChunkCase) -> ByteArray {
  proof_token_name(case.event, case.aid)
}

/// A reference input holding one token of `policy_id` named `name`.
fn reference_holding(policy_id: PolicyId, name: ByteArray, n: Int) -> Input {
  input_at(
    out_ref(seed_tx_id, n),
    Output {
      ..ada_output(
        from_verification_key(
          #"0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee",
        ),
        2_000_000,
      ),
      value: from_lovelace(2_000_000) |> merge(from_asset(policy_id, name, 1)),
    },
  )
}

fn references(policy_id: PolicyId, names: List<ByteArray>) -> List<Input> {
  list.indexed_map(names, fn(n, name) { reference_holding(policy_id, name, n) })
}

/// The premint transaction: the proof token minted, the certificates in `referenced` as reference inputs and the ones in
/// `burned` burned.
fn premint_tx(
  case: vec.MultiChunkCase,
  referenced: List<ByteArray>,
  burned: List<ByteArray>,
) -> Transaction {
  let burns = list.foldr(
    burned,
    zero,
    fn(name, acc) { acc |> merge(from_asset(certificate_policy, name, -1)) },
  )
  Transaction {
    ..placeholder,
    reference_inputs: references(certificate_policy, referenced),
    mint: from_asset(policy, proof_name(case), 1) |> merge(burns),
  }
}

fn all_certificates(case: vec.MultiChunkCase) -> List<ByteArray> {
  list.indexed_map(case.values, fn(i, _) { certificate_for(case, i) })
}

fn premint(redeemer: HashProofRedeemer, tx: Transaction) -> Bool {
  hash_proof.hash_proof.mint(certificate_policy, redeemer, policy, tx)
}

// ---------------------------------------------------------------------
// honest premints of the real events
// ---------------------------------------------------------------------

test accept_group_with_certificates_in_reference_inputs() {
  premint(
    redeemer_of(vec.group),
    premint_tx(vec.group, all_certificates(vec.group), []),
  )
}

test accept_gleif_root_with_certificates_in_reference_inputs() {
  premint(
    redeemer_of(vec.gleif),
    premint_tx(vec.gleif, all_certificates(vec.gleif), []),
  )
}

test accept_group_with_certificates_burned_in_the_same_transaction() {
  premint(
    redeemer_of(vec.group),
    premint_tx(vec.group, [], all_certificates(vec.group)),
  )
}

test accept_group_with_one_certificate_referenced_and_one_burned() {
  premint(
    redeemer_of(vec.group),
    premint_tx(
      vec.group,
      [certificate_for(vec.group, 0)],
      [certificate_for(vec.group, 1)],
    ),
  )
}

test accept_inception_at_the_bound() {
  expect bytearray.length(vec.at_bound.event) == 2048
  premint(
    redeemer_of(vec.at_bound),
    premint_tx(vec.at_bound, all_certificates(vec.at_bound), []),
  )
}

/// The fixture of the refusal below is what it says: one byte over the bound.
test the_over_bound_inception_is_2049_bytes() {
  bytearray.length(vec.over_bound.event) == 2049 && bytearray.length(
    vec.at_bound.event,
  ) == 2048
}

/// One byte over the bound: every certificate is real and the digest is the event's own, and the premint still refuses.
test reject_inception_above_the_bound() fail {
  premint(
    redeemer_of(vec.over_bound),
    premint_tx(vec.over_bound, all_certificates(vec.over_bound), []),
  )
}

/// The token name is over the final bytes whatever the path: the single-chunk name function.
test the_proof_token_name_is_the_one_the_booking_reads() {
  proof_name(vec.group) == proof_token_name(vec.group.event, vec.group.aid) && bytearray.length(
    proof_name(vec.group),
  ) == 32
}

// ---------------------------------------------------------------------
// refusals: the claimed values
// ---------------------------------------------------------------------

/// A value the first chunk does not have, with no certificate for it.
test reject_wrong_value_without_a_certificate() fail {
  let junk = blake2b_256("not a chunk value")
  let r = HashProofRedeemer {
    ..redeemer_of(vec.group),
    values: [junk, value_at(vec.group, 1)],
  }
  premint(r, premint_tx(vec.group, all_certificates(vec.group), []))
}

/// A wrong value that has a certificate token in a reference input: the root over the claimed values is not the digest.
test reject_wrong_value_even_with_a_certificate_for_it() fail {
  let junk = blake2b_256("not a chunk value")
  let r = HashProofRedeemer {
    ..redeemer_of(vec.group),
    values: [junk, value_at(vec.group, 1)],
  }
  let junk_certificate = chunk_certificate_name(
    0,
    chunk_at(vec.group.preimage, 0),
    junk,
  )
  premint(
    r,
    premint_tx(vec.group, [junk_certificate, certificate_for(vec.group, 1)], []),
  )
}

test reject_missing_value() fail {
  let r = HashProofRedeemer {
    ..redeemer_of(vec.group),
    values: [value_at(vec.group, 0)],
  }
  premint(r, premint_tx(vec.group, all_certificates(vec.group), []))
}

test reject_no_values_for_an_event_over_1024_bytes() fail {
  let r = HashProofRedeemer { ..redeemer_of(vec.group), values: [] }
  premint(r, premint_tx(vec.group, all_certificates(vec.group), []))
}

/// A third value for a two-chunk event, certified under a third index so only the count is wrong.
test reject_extra_value() fail {
  let extra = blake2b_256("one more")
  let r = HashProofRedeemer {
    ..redeemer_of(vec.group),
    values: [value_at(vec.group, 0), value_at(vec.group, 1), extra],
  }
  let extra_certificate = chunk_certificate_name(2, "", extra)
  premint(
    r,
    premint_tx(
      vec.group,
      [
        certificate_for(vec.group, 0),
        certificate_for(vec.group, 1),
        extra_certificate,
      ],
      [],
    ),
  )
}

test reject_reordered_values() fail {
  let r = HashProofRedeemer {
    ..redeemer_of(vec.group),
    values: [value_at(vec.group, 1), value_at(vec.group, 0)],
  }
  premint(r, premint_tx(vec.group, all_certificates(vec.group), []))
}

/// A certificate for the true chunk at the next index (a real certificate for another computation): the claimed value is
/// the value that computation has.
test reject_value_of_the_chunk_at_another_index() fail {
  let chunk = chunk_at(vec.group.preimage, 0)
  let shifted = blake3_stream.chunk_cv(chunk, 1)
  let r = HashProofRedeemer {
    ..redeemer_of(vec.group),
    values: [shifted, value_at(vec.group, 1)],
  }
  premint(
    r,
    premint_tx(
      vec.group,
      [chunk_certificate_name(1, chunk, shifted), certificate_for(vec.group, 1)],
      [],
    ),
  )
}

/// A claimed value that is not 32 bytes cannot be a chunk value.
test reject_value_of_another_width() fail {
  let r = HashProofRedeemer {
    ..redeemer_of(vec.group),
    values: [bytearray.take(value_at(vec.group, 0), 31), value_at(vec.group, 1)],
  }
  premint(r, premint_tx(vec.group, all_certificates(vec.group), []))
}

/// An inception of at most 1,024 bytes is proved inline: claimed values have no place beside it.
test reject_claimed_values_on_the_inline_path() fail {
  let inline_bytes = rv.pos_witnessed_evidence.event_bytes
  let inline_aid = rv.pos_witnessed_datum.cesr_aid
  let r = HashProofRedeemer {
    input_bytes: inline_bytes,
    cesr_aid: inline_aid,
    values: [blake2b_256("x"), blake2b_256("y")],
  }
  hash_proof.hash_proof.mint(
    certificate_policy,
    r,
    policy,
    Transaction {
      ..placeholder,
      mint: from_asset(policy, proof_token_name(inline_bytes, inline_aid), 1),
    },
  )
}

// ---------------------------------------------------------------------
// refusals: the certificates
// ---------------------------------------------------------------------

test reject_when_no_certificate_is_present() fail {
  premint(redeemer_of(vec.group), premint_tx(vec.group, [], []))
}

test reject_when_one_certificate_is_missing() fail {
  premint(
    redeemer_of(vec.group),
    premint_tx(vec.group, [certificate_for(vec.group, 0)], []),
  )
}

test reject_when_the_second_certificate_is_missing_and_the_first_is_burned() fail {
  premint(
    redeemer_of(vec.group),
    premint_tx(vec.group, [], [certificate_for(vec.group, 0)]),
  )
}

/// The right names under another policy.
test reject_certificates_under_another_policy() fail {
  let tx = Transaction {
    ..placeholder,
    reference_inputs: references(other_policy, all_certificates(vec.group)),
    mint: from_asset(policy, proof_name(vec.group), 1),
  }
  premint(redeemer_of(vec.group), tx)
}

/// Burns of the right names under another policy.
test reject_certificate_burns_under_another_policy() fail {
  let burns: Value = list.foldr(
    all_certificates(vec.group),
    zero,
    fn(name, acc) { acc |> merge(from_asset(other_policy, name, -1)) },
  )
  let tx = Transaction {
    ..placeholder,
    mint: from_asset(policy, proof_name(vec.group), 1) |> merge(burns),
  }
  premint(redeemer_of(vec.group), tx)
}

/// Certificates for another event: the GLEIF chunks, the right count.
test reject_certificates_for_other_bytes() fail {
  premint(
    redeemer_of(vec.group),
    premint_tx(vec.group, all_certificates(vec.gleif), []),
  )
}

/// A certificate for the same index and value over a chunk that differs by one byte.
test reject_certificate_for_a_chunk_that_differs_by_one_byte() fail {
  let chunk = chunk_at(vec.group.preimage, 0)
  let changed = bytearray.push(bytearray.drop(chunk, 1), 0)
  premint(
    redeemer_of(vec.group),
    premint_tx(
      vec.group,
      [
        chunk_certificate_name(0, changed, value_at(vec.group, 0)),
        certificate_for(vec.group, 1),
      ],
      [],
    ),
  )
}

/// The certificate tokens only appear in an output of the transaction: neither a reference input nor a burn.
test reject_certificates_only_in_an_output() fail {
  let held: Value = list.foldr(
    all_certificates(vec.group),
    zero,
    fn(name, acc) { acc |> merge(from_asset(certificate_policy, name, 1)) },
  )
  let tx = Transaction {
    ..placeholder,
    outputs: [
      Output {
        ..ada_output(
          from_verification_key(
            #"0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee",
          ),
          2_000_000,
        ),
        value: from_lovelace(2_000_000) |> merge(held),
      },
    ],
    mint: from_asset(policy, proof_name(vec.group), 1),
  }
  premint(redeemer_of(vec.group), tx)
}

// ---------------------------------------------------------------------
// refusals: the event and the mint map
// ---------------------------------------------------------------------

/// The digest is over the dressed preimage: one byte of the event changed, every certificate and the claimed values left.
test reject_tampered_event_with_the_honest_certificates() fail {
  let tampered = bytearray.push(bytearray.take(vec.group.event, 1049), 0x7c)
  let r = HashProofRedeemer { ..redeemer_of(vec.group), input_bytes: tampered }
  let tx = Transaction {
    ..placeholder,
    reference_inputs: references(
      certificate_policy,
      all_certificates(vec.group),
    ),
    mint: from_asset(policy, proof_token_name(tampered, vec.group.aid), 1),
  }
  premint(r, tx)
}

test reject_another_identifier_payload() fail {
  let r = HashProofRedeemer {
    ..redeemer_of(vec.group),
    cesr_aid: vec.gleif.aid,
  }
  premint(r, premint_tx(vec.group, all_certificates(vec.group), []))
}

test reject_proof_token_of_another_name() fail {
  let tx = Transaction {
    ..placeholder,
    reference_inputs: references(
      certificate_policy,
      all_certificates(vec.group),
    ),
    mint: from_asset(policy, proof_name(vec.gleif), 1),
  }
  premint(redeemer_of(vec.group), tx)
}

test reject_proof_token_quantity_two() fail {
  let tx = Transaction {
    ..placeholder,
    reference_inputs: references(
      certificate_policy,
      all_certificates(vec.group),
    ),
    mint: from_asset(policy, proof_name(vec.group), 2),
  }
  premint(redeemer_of(vec.group), tx)
}

// ---------------------------------------------------------------------
// the burn branch is unchanged
// ---------------------------------------------------------------------

test accept_burn_of_the_proof_token() {
  premint(
    HashProofRedeemer { input_bytes: #"", cesr_aid: #"", values: [] },
    Transaction {
      ..placeholder,
      mint: from_asset(policy, proof_name(vec.group), -1),
    },
  )
}

// ---------------------------------------------------------------------
// the lookup reads the reference inputs and the burns, nothing else, and at the index of the chunk
// ---------------------------------------------------------------------

/// Both genuine certificates sit in ordinary spent inputs and come back in an output, with no certificate minted or burned:
/// neither a reference input nor a burn.
test reject_certificates_only_in_spent_inputs() fail {
  let held: Value = list.foldr(
    all_certificates(vec.group),
    zero,
    fn(name, acc) { acc |> merge(from_asset(certificate_policy, name, 1)) },
  )
  let tx = Transaction {
    ..placeholder,
    inputs: references(certificate_policy, all_certificates(vec.group)),
    outputs: [
      Output {
        ..ada_output(
          from_verification_key(
            #"0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee",
          ),
          2_000_000,
        ),
        value: from_lovelace(2_000_000) |> merge(held),
      },
    ],
    mint: from_asset(policy, proof_name(vec.group), 1),
  }
  premint(redeemer_of(vec.group), tx)
}

/// The claimed values are the true ones; the certificates present are for the same chunks and values at the other index.
test reject_true_values_certified_at_the_other_index() fail {
  let c0 = chunk_at(vec.group.preimage, 0)
  let c1 = chunk_at(vec.group.preimage, 1)
  premint(
    redeemer_of(vec.group),
    premint_tx(
      vec.group,
      [
        chunk_certificate_name(1, c0, value_at(vec.group, 0)),
        chunk_certificate_name(0, c1, value_at(vec.group, 1)),
      ],
      [],
    ),
  )
}
