//// The chunk-certificate policy: one token states that one BLAKE3 chunk, at one index, has one chaining value.
////
//// Every test drives the REAL `chunk_certificate.chunk_certificate.mint` handler on a full `Transaction`. The expected
//// token names are computed here from the plain definition (`blake2b_256(index ‖ chunk ‖ value)`, the index as eight
//// big-endian bytes) and, for the real events, taken from the vectors the off-chain generator wrote from its own
//// BLAKE3 implementation, never from the validator under test.

use aiken/builtin
use aiken/collection/list
use aiken/crypto.{blake2b_256}
use aiken/primitive/bytearray
use cage_context.{mint_context}
use cardano/assets.{PolicyId, from_asset, merge}
use cardano/transaction.{Transaction}
use cardano_keri/checkpoint/multi_chunk_vectors as vec
use cardano_keri/chunk_certificate_name.{chunk_certificate_name}
use chunk_certificate.{ChunkCertificateRedeemer}

const policy: PolicyId =
  #"5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c"

/// The name by its plain definition, independent of the library under test.
fn plain_name(index: Int, chunk: ByteArray, value: ByteArray) -> ByteArray {
  blake2b_256(
    bytearray.concat(
      bytearray.concat(bytearray.from_int_big_endian(index, 8), chunk),
      value,
    ),
  )
}

fn chunk_at(preimage: ByteArray, index: Int) -> ByteArray {
  builtin.slice_bytearray(index * 1024, 1024, preimage)
}

fn value_at(case: vec.MultiChunkCase, index: Int) -> ByteArray {
  expect Some(value) = list.at(case.values, index)
  value
}

fn mint_only(name: ByteArray, quantity: Int) -> Transaction {
  mint_context([], [], from_asset(policy, name, quantity))
}

fn redeemer(case: vec.MultiChunkCase, index: Int) -> ChunkCertificateRedeemer {
  ChunkCertificateRedeemer { index, chunk: chunk_at(case.preimage, index) }
}

fn honest_name(case: vec.MultiChunkCase, index: Int) -> ByteArray {
  plain_name(index, chunk_at(case.preimage, index), value_at(case, index))
}

// ---------------------------------------------------------------------
// the name
// ---------------------------------------------------------------------

test name_is_the_plain_definition_on_every_vector() {
  list.all(
    vec.name_cases,
    fn(c) {
      chunk_certificate_name(c.index, c.chunk, c.value) == c.name && plain_name(
        c.index,
        c.chunk,
        c.value,
      ) == c.name
    },
  )
}

test name_vectors_cover_the_edges() {
  // an empty list of vectors would make the test above pass having tested nothing
  list.length(vec.name_cases) >= 5 && list.any(
    vec.name_cases,
    fn(c) { c.index == 0 },
  ) && list.any(vec.name_cases, fn(c) { c.index > 255 }) && list.any(
    vec.name_cases,
    fn(c) { bytearray.length(c.chunk) == 1024 },
  ) && list.any(vec.name_cases, fn(c) { bytearray.length(c.chunk) == 1 })
}

test name_binds_the_index() {
  let chunk = chunk_at(vec.group.preimage, 0)
  let value = value_at(vec.group, 0)
  chunk_certificate_name(0, chunk, value) != chunk_certificate_name(
    1,
    chunk,
    value,
  )
}

test name_binds_the_chunk() {
  let chunk = chunk_at(vec.group.preimage, 0)
  let other = bytearray.push(bytearray.drop(chunk, 1), 0)
  let value = value_at(vec.group, 0)
  chunk_certificate_name(0, chunk, value) != chunk_certificate_name(
    0,
    other,
    value,
  )
}

test name_binds_the_value() {
  let chunk = chunk_at(vec.group.preimage, 0)
  chunk_certificate_name(0, chunk, value_at(vec.group, 0)) != chunk_certificate_name(
    0,
    chunk,
    value_at(vec.group, 1),
  )
}

// ---------------------------------------------------------------------
// honest mints: the real events, a full chunk and a partial one
// ---------------------------------------------------------------------

test accept_mint_group_full_chunk() {
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_only(honest_name(vec.group, 0), 1),
  )
}

test accept_mint_group_partial_chunk() {
  // 1,050 bytes: the second chunk holds 26
  expect bytearray.length(chunk_at(vec.group.preimage, 1)) == 26
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 1),
    policy,
    mint_only(honest_name(vec.group, 1), 1),
  )
}

test accept_mint_gleif_chunks() {
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.gleif, 0),
    policy,
    mint_only(honest_name(vec.gleif, 0), 1),
  ) && chunk_certificate.chunk_certificate.mint(
    redeemer(vec.gleif, 1),
    policy,
    mint_only(honest_name(vec.gleif, 1), 1),
  )
}

test accept_mint_at_the_bound_second_chunk() {
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.at_bound, 1),
    policy,
    mint_only(honest_name(vec.at_bound, 1), 1),
  )
}

/// The policy computes the value itself: the name the test builds from the vectors' value is the one it must land on.
test the_name_is_over_the_value_the_transaction_computes() {
  let r = redeemer(vec.group, 0)
  chunk_certificate.chunk_certificate.mint(
    r,
    policy,
    mint_only(chunk_certificate_name(0, r.chunk, value_at(vec.group, 0)), 1),
  )
}

// ---------------------------------------------------------------------
// refusals: the name
// ---------------------------------------------------------------------

/// A name over a value the chunk does not have: the other chunk's value.
test reject_name_over_another_value() fail {
  let chunk = chunk_at(vec.group.preimage, 0)
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_only(plain_name(0, chunk, value_at(vec.group, 1)), 1),
  )
}

/// A name over a made-up value.
test reject_name_over_a_made_up_value() fail {
  let chunk = chunk_at(vec.group.preimage, 0)
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_only(
      plain_name(
        0,
        chunk,
        #"00000000000000000000000000000000000000000000000000000000000000",
      ),
      1,
    ),
  )
}

/// The chunk and its true value, named at the next index.
test reject_name_at_another_index() fail {
  let chunk = chunk_at(vec.group.preimage, 0)
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_only(plain_name(1, chunk, value_at(vec.group, 0)), 1),
  )
}

/// The name of a different chunk of the same event.
test reject_name_of_another_chunk() fail {
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_only(honest_name(vec.group, 1), 1),
  )
}

/// The index is one byte wide in the name: not the fixed eight.
test reject_name_with_a_narrow_index() fail {
  let chunk = chunk_at(vec.group.preimage, 0)
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_only(
      blake2b_256(
        bytearray.concat(bytearray.concat(#"00", chunk), value_at(vec.group, 0)),
      ),
      1,
    ),
  )
}

/// The redeemer names a chunk whose value is not the one the name carries: one byte of the chunk changed.
test reject_redeemer_chunk_differs_from_the_named_chunk() fail {
  let chunk = chunk_at(vec.group.preimage, 0)
  let changed = bytearray.push(bytearray.drop(chunk, 1), 0)
  chunk_certificate.chunk_certificate.mint(
    ChunkCertificateRedeemer { index: 0, chunk: changed },
    policy,
    mint_only(honest_name(vec.group, 0), 1),
  )
}

// ---------------------------------------------------------------------
// refusals: the chunk
// ---------------------------------------------------------------------

test reject_empty_chunk() fail {
  chunk_certificate.chunk_certificate.mint(
    ChunkCertificateRedeemer { index: 0, chunk: #"" },
    policy,
    mint_only(plain_name(0, #"", value_at(vec.group, 0)), 1),
  )
}

test the_over_long_chunk_is_1025_bytes() {
  bytearray.length(bytearray.push(chunk_at(vec.group.preimage, 0), 0)) == 1025
}

test reject_chunk_over_1024_bytes() fail {
  let chunk = bytearray.push(chunk_at(vec.group.preimage, 0), 0)
  chunk_certificate.chunk_certificate.mint(
    ChunkCertificateRedeemer { index: 0, chunk },
    policy,
    mint_only(plain_name(0, chunk, value_at(vec.group, 0)), 1),
  )
}

test reject_negative_index() fail {
  let chunk = chunk_at(vec.group.preimage, 0)
  chunk_certificate.chunk_certificate.mint(
    ChunkCertificateRedeemer { index: -1, chunk },
    policy,
    mint_only(honest_name(vec.group, 0), 1),
  )
}

test reject_index_beyond_eight_bytes() fail {
  let chunk = chunk_at(vec.group.preimage, 0)
  chunk_certificate.chunk_certificate.mint(
    ChunkCertificateRedeemer { index: 18446744073709551616, chunk },
    policy,
    mint_only(honest_name(vec.group, 0), 1),
  )
}

// ---------------------------------------------------------------------
// refusals: the shape of the mint map
// ---------------------------------------------------------------------

test reject_quantity_two() fail {
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_only(honest_name(vec.group, 0), 2),
  )
}

test reject_two_names_in_one_mint() fail {
  let value = from_asset(policy, honest_name(vec.group, 0), 1)
    |> merge(from_asset(policy, honest_name(vec.group, 1), 1))
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_context([], [], value),
  )
}

/// Nothing else under the policy: an honest mint beside a second, unrelated name.
test reject_extra_name_under_the_policy() fail {
  let value = from_asset(policy, honest_name(vec.group, 0), 1)
    |> merge(from_asset(policy, "other", 1))
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_context([], [], value),
  )
}

/// A burn entry beside the honest mint entry is not the single-entry shape.
test reject_mint_with_a_burn_entry_beside() fail {
  let value = from_asset(policy, honest_name(vec.group, 0), 1)
    |> merge(from_asset(policy, honest_name(vec.group, 1), -1))
  chunk_certificate.chunk_certificate.mint(
    redeemer(vec.group, 0),
    policy,
    mint_context([], [], value),
  )
}

// ---------------------------------------------------------------------
// burns are always permitted
// ---------------------------------------------------------------------

test accept_burn_with_an_empty_redeemer() {
  chunk_certificate.chunk_certificate.mint(
    ChunkCertificateRedeemer { index: 0, chunk: #"" },
    policy,
    mint_only(honest_name(vec.group, 0), -1),
  )
}

test accept_burn_of_a_name_nothing_computed() {
  chunk_certificate.chunk_certificate.mint(
    ChunkCertificateRedeemer { index: 7, chunk: #"00" },
    policy,
    mint_only("never a certificate", -3),
  )
}

test accept_batch_burn() {
  let value = from_asset(policy, honest_name(vec.group, 0), -1)
    |> merge(from_asset(policy, honest_name(vec.group, 1), -1))
  chunk_certificate.chunk_certificate.mint(
    ChunkCertificateRedeemer { index: 0, chunk: #"" },
    policy,
    mint_context([], [], value),
  )
}

/// No positive entry may ride the burn branch.
test reject_burn_branch_with_a_positive_entry() fail {
  let value = from_asset(policy, honest_name(vec.group, 0), -1)
    |> merge(from_asset(policy, honest_name(vec.group, 1), 1))
  chunk_certificate.chunk_certificate.mint(
    ChunkCertificateRedeemer { index: 0, chunk: #"" },
    policy,
    mint_context([], [], value),
  )
}
