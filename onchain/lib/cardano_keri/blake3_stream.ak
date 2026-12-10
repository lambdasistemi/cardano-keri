use cardano_keri/blake3

pub fn hash(input: ByteArray) -> ByteArray {
  blake3.hash(input)
}

pub fn chunk_cv(_input: ByteArray, _index: Int) -> ByteArray {
  fail
}

pub fn parent_cv(_left: ByteArray, _right: ByteArray) -> ByteArray {
  fail
}

pub fn parent_root(_left: ByteArray, _right: ByteArray) -> ByteArray {
  fail
}

pub fn single_root(input: ByteArray) -> ByteArray {
  blake3.hash(input)
}

pub fn root_from_chunks(_values: List<ByteArray>) -> ByteArray {
  fail
}
