//// The hash-proof minting policy (the first transaction of a registration).
////
//// Applied to the policy id of the chunk certificates (`chunk_certificate`). A mint proves, in its own transaction, that the
//// expensive blake3 work binding an inception event to its own digest was done. The event is read by the structural reader from
//// its exact bytes; no position is supplied. The digest `d` is the blake3 of the event with `d` blanked, and with `i` blanked as
//// well when the identifier is itself a digest (keripy's dressing). The redeemer names the raw 32 byte payload of the identifier
//// `i`, whatever its code: for a key identifier it is the key, for a digest identifier it is the digest.
////
//// An event of at most 1,024 bytes is one blake3 chunk and is hashed here; the redeemer's claimed values are empty. An event
//// over 1,024 bytes, up to the size bound, is hashed in chunks of 1,024 bytes: the mint cuts the dressed preimage itself, takes
//// one claimed chaining value per chunk, requires a certificate for each (index, chunk, value) in a reference input or burned
//// in this transaction, and requires the root combined from the claimed values to be the event's digest.
////
//// The token name stays over the FINAL bytes, `proof_token_name(input_bytes, cesr_aid)`, on both paths, so the registration,
//// which holds the same bytes, recomputes it with one cheap native blake2b. Burning is always permitted: the registration
//// transaction burns the proof.
////
//// Trust note: the policy proves that the event's `d` is its own digest and that the raw payload of its `i` is
//// `cesr_aid`. A fake event over self-authored bytes buys an attacker nothing beyond honest self-registration: the
//// registration still requires the binding to the datum and the controller signatures over the same bytes. A forged
//// certificate needs a BLAKE2b-256 collision.

use aiken/collection/dict
use aiken/primitive/bytearray
use cardano/assets.{PolicyId, tokens}
use cardano/transaction.{Transaction}
use cardano_keri/burns.{all_burns}
use cardano_keri/checkpoint/own_digest.{chunk_size, multi_chunk_proven, proven}
use cardano_keri/checkpoint/registration.{proof_token_name}

/// The redeemer: the FINAL keripy `icp` serialization, the raw 32 byte payload of its identifier and, for an event over 1,024
/// bytes, the claimed chaining value of each 1,024-byte chunk of the digest preimage, in order (empty otherwise).
pub type HashProofRedeemer {
  input_bytes: ByteArray,
  cesr_aid: ByteArray,
  values: List<ByteArray>,
}

validator hash_proof(certificate_policy: PolicyId) {
  mint(redeemer: HashProofRedeemer, policy_id: PolicyId, tx: Transaction) {
    let entries = dict.to_pairs(tokens(tx.mint, policy_id))
    if all_burns(entries) {
      // H4 — burn branch: burning is always permitted, no other checks
      // (the redeemer content is ignored).
      True
    } else {
      let HashProofRedeemer { input_bytes, cesr_aid, values } = redeemer
      expect bytearray.length(cesr_aid) == 32
      // H1, H2 — the event's own digest is the blake3 of its dressed preimage and the payload of its identifier is the
      // claimed one: in one chunk, or in chunks bound to certificates.
      let proof_holds = if bytearray.length(input_bytes) <= chunk_size {
        values == [] && proven(input_bytes, cesr_aid)
      } else {
        multi_chunk_proven(
          input_bytes,
          cesr_aid,
          values,
          certificate_policy,
          tx,
        )
      }
      expect proof_holds
      // H3 — exactly one entry under this policy: the pair-binding name
      // over the FINAL bytes at quantity one (full-map inspection).
      expect [Pair(minted_name, minted_qty)] = entries
      expect minted_name == proof_token_name(input_bytes, cesr_aid)
      expect minted_qty == 1
      True
    }
  }

  else(_) {
    fail
  }
}
