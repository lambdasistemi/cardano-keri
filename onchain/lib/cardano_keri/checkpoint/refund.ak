//// The refund address a version 2 checkpoint carries (Lean `Live.refundTo`).
////
//// The datum holds the address as ledger bytes: the header byte (address
//// type in the high nibble, network in the low one) followed by the payment
//// credential hash and, for a base address, the stake credential hash. A
//// conviction compares the ledger bytes of an output's address with them.

use aiken/primitive/bytearray
use cardano/address.{Address, Inline, Script, VerificationKey}

/// The ledger bytes of an address on the network, `None` for an address no
/// payable refund can equal (a pointer stake part).
pub fn ledger_bytes(network_id: Int, address: Address) -> Option<ByteArray> {
  let Address { payment_credential, stake_credential } = address
  let (payment_kind, payment_hash) = when payment_credential is {
    VerificationKey(hash) -> (0, hash)
    Script(hash) -> (1, hash)
  }
  when stake_credential is {
    None ->
      Some(bytearray.push(payment_hash, ( 6 + payment_kind ) * 16 + network_id))
    Some(Inline(VerificationKey(stake_hash))) ->
      Some(
        bytearray.push(
          bytearray.concat(payment_hash, stake_hash),
          payment_kind * 16 + network_id,
        ),
      )
    Some(Inline(Script(stake_hash))) ->
      Some(
        bytearray.push(
          bytearray.concat(payment_hash, stake_hash),
          ( payment_kind + 2 ) * 16 + network_id,
        ),
      )
    _ -> None
  }
}

/// The bytes are the ledger bytes of a payable address on the network: a base address of 57 bytes (header types 0
/// to 3) or an enterprise address of 29 bytes (header types 6 and 7).
pub fn payable(network_id: Int, address: ByteArray) -> Bool {
  let length = bytearray.length(address)
  if length != 29 && length != 57 {
    False
  } else {
    let header = bytearray.at(address, 0)
    let kind = header / 16
    header % 16 == network_id && if length == 29 {
      kind == 6 || kind == 7
    } else {
      kind < 4
    }
  }
}
