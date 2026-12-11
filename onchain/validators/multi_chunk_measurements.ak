//// Execution-unit measurements of the chunk-certificate scheme and of the size bound (#706).
////
//// Same method as `hash_proof_measurements.ak`: every fixture is a top-level `const` (folded at compile time, not charged to
//// the measured cost) and each `test measure_*` runs the REAL handler or function on its accept path, so
////
////   aiken check --plain-numbers -m measure_multi_chunk
////
//// reports the memory and steps of one honest run, against the limits in force: 17.5 M memory, 10 G steps and 16,384
//// bytes per transaction. The inceptions are the real 1,050-byte group and the generated 2,048-byte inception with its own
//// digest; the booking and advance binders are measured on an honest event stretched through its anchor to 2,048 bytes.
////
//// This module adds no validator behavior.

use aiken/builtin
use aiken/collection/list
use cage_context.{ada_output, input_at, out_ref, seed_tx_id}
use cardano/address.{from_verification_key}
use cardano/assets.{PolicyId, from_asset, from_lovelace, merge}
use cardano/transaction.{Input, Output, Transaction, placeholder}
use cardano_keri/blake3_stream.{root_from_chunks}
use cardano_keri/checkpoint/advance.{
  AdvanceEvidence, event_binding as advance_binding,
}
use cardano_keri/checkpoint/advance_vectors as adv
use cardano_keri/checkpoint/multi_chunk_vectors as vec
use cardano_keri/checkpoint/padded_event.{padded}
use cardano_keri/checkpoint/registration.{
  RegistrationEvidence, event_binding as registration_binding, proof_token_name,
}
use cardano_keri/checkpoint/registration_vectors as reg
use cardano_keri/checkpoint/spelling_fixture
use cardano_keri/chunk_certificate_name.{chunk_certificate_name}
use chunk_certificate.{ChunkCertificateRedeemer}
use hash_proof.{HashProofRedeemer}

const policy: PolicyId =
  #"4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a"

const certificate_policy: PolicyId =
  #"5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c"

fn nth(items: List<ByteArray>, index: Int) -> ByteArray {
  expect Some(item) = list.at(items, index)
  item
}

fn chunk_of(case: vec.MultiChunkCase, index: Int) -> ByteArray {
  builtin.slice_bytearray(index * 1024, 1024, case.preimage)
}

// ---------------------------------------------------------------------
// certificate mint: a full chunk and a partial one
// ---------------------------------------------------------------------

const full_redeemer: ChunkCertificateRedeemer =
  ChunkCertificateRedeemer { index: 0, chunk: chunk_of(vec.group, 0) }

const partial_redeemer: ChunkCertificateRedeemer =
  ChunkCertificateRedeemer { index: 1, chunk: chunk_of(vec.group, 1) }

fn mint_of(case: vec.MultiChunkCase, index: Int) -> Transaction {
  Transaction {
    ..placeholder,
    mint: from_asset(certificate_policy, nth(case.names, index), 1),
  }
}

const tx_full: Transaction = mint_of(vec.group, 0)

const tx_partial: Transaction = mint_of(vec.group, 1)

// one full 1,024-byte chunk: 16 compressed blocks
test measure_multi_chunk_certificate_mint_full_chunk() {
  chunk_certificate.chunk_certificate.mint(
    full_redeemer,
    certificate_policy,
    tx_full,
  )
}

// the 26-byte last chunk of the group inception: one block
test measure_multi_chunk_certificate_mint_partial_chunk() {
  chunk_certificate.chunk_certificate.mint(
    partial_redeemer,
    certificate_policy,
    tx_partial,
  )
}

// ---------------------------------------------------------------------
// premint at two chunks, the certificates in reference inputs
// ---------------------------------------------------------------------

fn certificate_input(name: ByteArray, n: Int) -> Input {
  input_at(
    out_ref(seed_tx_id, n),
    Output {
      ..ada_output(
        from_verification_key(
          #"0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee0bee",
        ),
        2_000_000,
      ),
      value: from_lovelace(2_000_000)
        |> merge(from_asset(certificate_policy, name, 1)),
    },
  )
}

fn premint_tx_of(case: vec.MultiChunkCase) -> Transaction {
  Transaction {
    ..placeholder,
    reference_inputs: list.indexed_map(
      case.names,
      fn(n, name) { certificate_input(name, n) },
    ),
    mint: from_asset(policy, proof_token_name(case.event, case.aid), 1),
  }
}

fn premint_redeemer_of(case: vec.MultiChunkCase) -> HashProofRedeemer {
  HashProofRedeemer {
    input_bytes: case.event,
    cesr_aid: case.aid,
    values: case.values,
  }
}

const group_redeemer: HashProofRedeemer = premint_redeemer_of(vec.group)

const group_tx: Transaction = premint_tx_of(vec.group)

const bound_redeemer: HashProofRedeemer = premint_redeemer_of(vec.at_bound)

const bound_tx: Transaction = premint_tx_of(vec.at_bound)

// 1,050 bytes: two chunks, two names, one parent compression
test measure_multi_chunk_premint_group_1050b() {
  hash_proof.hash_proof.mint(
    certificate_policy,
    group_redeemer,
    policy,
    group_tx,
  )
}

// 2,048 bytes: the bound, two full chunks
test measure_multi_chunk_premint_bound_2048b() {
  hash_proof.hash_proof.mint(
    certificate_policy,
    bound_redeemer,
    policy,
    bound_tx,
  )
}

// ---------------------------------------------------------------------
// the BLAKE2b binding and the tree, apart
// ---------------------------------------------------------------------

const bound_chunk: ByteArray = chunk_of(vec.at_bound, 0)

const bound_value: ByteArray = nth(vec.at_bound.values, 0)

// the name of one certificate over a full chunk: one blake2b_256 of 1,064 bytes (the premint computes two)
test measure_multi_chunk_certificate_name_full_chunk() {
  chunk_certificate_name(0, bound_chunk, bound_value) == nth(
    vec.at_bound.names,
    0,
  )
}

// the proof token's name over the 2,048-byte event: one blake2b_256
test measure_multi_chunk_proof_token_name_bound() {
  bytearrayless(proof_token_name(vec.at_bound.event, vec.at_bound.aid))
}

fn bytearrayless(name: ByteArray) -> Bool {
  builtin.length_of_bytearray(name) == 32
}

// the tree: one parent compression over two values
test measure_multi_chunk_root_of_two_values() {
  root_from_chunks(vec.at_bound.values) == vec.at_bound.digest
}

// ---------------------------------------------------------------------
// the binders at the bound, against the same event at its signed size
// ---------------------------------------------------------------------

const registration_small: RegistrationEvidence = reg.pos_witnessed_evidence

const registration_bound: RegistrationEvidence =
  RegistrationEvidence {
    ..reg.pos_witnessed_evidence,
    event_bytes: padded(reg.pos_witnessed_evidence.event_bytes, 2048),
  }

const registration_spelling = spelling_fixture.of_view(reg.pos_witnessed_datum)

// booking's event binding, as signed (533 bytes)
test measure_multi_chunk_booking_binding_533b() {
  registration_binding(
    reg.pos_witnessed_datum,
    registration_spelling,
    registration_small,
  ) == registration.RegistrationValid
}

// booking's event binding at the bound (2,048 bytes)
test measure_multi_chunk_booking_binding_bound_2048b() {
  registration_binding(
    reg.pos_witnessed_datum,
    registration_spelling,
    registration_bound,
  ) == registration.RegistrationValid
}

const advance_small: AdvanceEvidence = adv.pos_adv_wit_2key_evidence

const advance_bound: AdvanceEvidence =
  AdvanceEvidence {
    ..adv.pos_adv_wit_2key_evidence,
    event_bytes: padded(adv.pos_adv_wit_2key_evidence.event_bytes, 2048),
  }

const advance_spelling = spelling_fixture.of_view(adv.pos_adv_wit_2key_created)

// advance's event binding, as signed
test measure_multi_chunk_advance_binding_signed_size() {
  advance_binding(adv.pos_adv_wit_2key_created, advance_spelling, advance_small) == advance.AdvanceEventValid
}

// advance's event binding at the bound (2,048 bytes)
test measure_multi_chunk_advance_binding_bound_2048b() {
  advance_binding(adv.pos_adv_wit_2key_created, advance_spelling, advance_bound) == advance.AdvanceEventValid
}
