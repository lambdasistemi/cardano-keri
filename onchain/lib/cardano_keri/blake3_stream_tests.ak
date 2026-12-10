use aiken/builtin
use cardano_keri/blake3
use cardano_keri/blake3_stream as stream
use cardano_keri/blake3_stream_gleif as gleif
use cardano_keri/blake3_stream_vectors.{input}

fn agrees(size: Int) -> Bool {
  let bytes = input(size)
  stream.single_root(bytes) == blake3.hash(bytes)
}

test single_chunk_compatibility() {
  and {
    agrees(1),
    agrees(44),
    agrees(300),
    agrees(1023),
    agrees(1024),
  }
}

fn first(bytes: ByteArray) -> ByteArray {
  stream.chunk_cv(builtin.slice_bytearray(0, 1024, bytes), 0)
}

fn second(bytes: ByteArray, index: Int) -> ByteArray {
  stream.chunk_cv(builtin.slice_bytearray(1024, 1024, bytes), index)
}

test gleif_one_shot() {
  stream.hash(gleif.preimage()) == gleif.digest
}

test gleif_chunk_composition() {
  let bytes = gleif.preimage()
  stream.root_from_chunks([first(bytes), second(bytes, 1)]) == gleif.digest
}

test separate_chunks_match_one_shot() {
  let bytes = input(2049)
  let last = stream.chunk_cv(builtin.slice_bytearray(2048, 1, bytes), 2)
  stream.root_from_chunks([first(bytes), second(bytes, 1), last]) == stream.hash(
    bytes,
  )
}

test wrong_chunk_index() {
  let bytes = gleif.preimage()
  stream.parent_root(first(bytes), second(bytes, 0)) != gleif.digest
}

test parent_requires_root_flag() {
  let bytes = gleif.preimage()
  stream.parent_cv(first(bytes), second(bytes, 1)) != gleif.digest
}

test swapped_parent_order() {
  let bytes = gleif.preimage()
  stream.parent_root(second(bytes, 1), first(bytes)) != gleif.digest
}

test single_root_differs_from_chunk_cv() {
  stream.single_root(input(64)) != stream.chunk_cv(input(64), 0)
}

test changed_input_changes_hash() {
  stream.hash(gleif.event) != gleif.digest
}

test refuse_no_chunks() fail {
  builtin.length_of_bytearray(stream.root_from_chunks([])) >= 0
}

test refuse_single_non_root_cv() fail {
  builtin.length_of_bytearray(stream.root_from_chunks([gleif.digest])) >= 0
}

test refuse_empty_non_root_chunk() fail {
  builtin.length_of_bytearray(stream.chunk_cv(#"", 0)) >= 0
}

test refuse_oversize_chunk() fail {
  builtin.length_of_bytearray(stream.chunk_cv(input(1025), 0)) >= 0
}

test refuse_negative_counter() fail {
  builtin.length_of_bytearray(stream.chunk_cv(input(1), -1)) >= 0
}

test refuse_counter_overflow() fail {
  builtin.length_of_bytearray(stream.chunk_cv(input(1), 18446744073709551616)) >= 0
}

test refuse_short_child() fail {
  builtin.length_of_bytearray(stream.parent_cv(gleif.digest, #"00")) >= 0
}

test refuse_oversize_single_root() fail {
  builtin.length_of_bytearray(stream.single_root(input(1025))) >= 0
}
