//// The name of a chunk certificate: the claim that one BLAKE3 chunk, at one index, has one chaining value.
////
//// `blake2b_256(index ‖ chunk ‖ value)`, with the index as a fixed eight-byte big-endian integer (the BLAKE3 chunk counter is a
//// 64-bit word) and the value as the 32-byte chaining value; fixed widths for the index and the value make the preimage
//// unambiguous, so two different (index, chunk, value) triples share a name only through a BLAKE2b-256 collision. The
//// certificate policy mints exactly this name; the premint looks for it. The Haskell twin is `chunkCertificateName` in
//// `Cardano.KERI.AID.Blake3.Chunks`; the generated vectors keep the two equal.

use aiken/crypto.{blake2b_256}
use aiken/primitive/bytearray

pub fn chunk_certificate_name(
  index: Int,
  chunk: ByteArray,
  value: ByteArray,
) -> ByteArray {
  blake2b_256(
    bytearray.concat(
      bytearray.concat(bytearray.from_int_big_endian(index, 8), chunk),
      value,
    ),
  )
}
