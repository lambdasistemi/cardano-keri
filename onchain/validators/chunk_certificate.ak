//// The chunk-certificate minting policy: one token states that one BLAKE3 chunk, at one index, has one chaining value.
////
//// Parameter-free. A mint computes the chaining value of the chunk named in the redeemer itself, with the index as the BLAKE3
//// chunk counter, and mints exactly one token under this policy, at quantity one, named
//// `blake2b_256(index ‖ chunk ‖ value)` (`chunk_certificate_name`). It refuses an empty chunk, a chunk over 1,024 bytes and an
//// index outside the eight bytes the name spells. Burning is always permitted: the premint that relies on a certificate may
//// burn it.
////
//// Trust note: the policy establishes nothing about any event. A token under it says only that a chunk had a value. The
//// premint decides which chunks and which values an event's digest needs; nothing here can make a wrong digest right.

use aiken/collection/dict
use aiken/primitive/bytearray
use cardano/assets.{PolicyId, tokens}
use cardano/transaction.{Transaction}
use cardano_keri/blake3_stream.{chunk_cv}
use cardano_keri/burns.{all_burns}
use cardano_keri/chunk_certificate_name.{chunk_certificate_name}

/// The redeemer: the chunk and its index, the BLAKE3 chunk counter.
pub type ChunkCertificateRedeemer {
  index: Int,
  chunk: ByteArray,
}

validator chunk_certificate {
  mint(redeemer: ChunkCertificateRedeemer, policy_id: PolicyId, tx: Transaction) {
    let entries = dict.to_pairs(tokens(tx.mint, policy_id))
    if all_burns(entries) {
      True
    } else {
      let ChunkCertificateRedeemer { index, chunk } = redeemer
      let size = bytearray.length(chunk)
      expect size >= 1 && size <= 1024
      expect index >= 0 && index < 18446744073709551616
      // the value is computed here, never taken from the redeemer
      let value = chunk_cv(chunk, index)
      // exactly one entry under this policy, at quantity one, named by the computation
      expect [Pair(name, quantity)] = entries
      expect name == chunk_certificate_name(index, chunk, value)
      expect quantity == 1
      True
    }
  }

  else(_) {
    fail
  }
}
