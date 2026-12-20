//// The repayment datum, written byte for byte for the tests of #757.
////
//// An output repays a spent input by carrying, inline, constructor 3 of the
//// application's datum sum holding the output reference of that input:
//// `Constr 3 [Constr 0 [transaction id, output index]]`. It is spelled here
//// from the builtin constructors, never produced by the code under test, so
//// a test that compares a validator's reading of it is comparing two
//// independent spellings of the same wire form.

use aiken/builtin
use cardano/address.{Address}
use cardano/assets.{from_lovelace}
use cardano/transaction.{InlineDatum, NoDatum, Output, OutputReference}

/// The datum that names `ref`.
pub fn repays(ref: OutputReference) -> Data {
  let reference_data: Data = builtin.constr_data(
    0,
    [builtin.b_data(ref.transaction_id), builtin.i_data(ref.output_index)],
  )
  builtin.constr_data(3, [reference_data])
}

/// An output paying `lovelace` to `address` that names `ref`.
pub fn pays_naming(
  address: Address,
  lovelace: Int,
  ref: OutputReference,
) -> Output {
  Output {
    address,
    value: from_lovelace(lovelace),
    datum: InlineDatum(repays(ref)),
    reference_script: None,
  }
}

/// An output paying `lovelace` to `address` with no datum.
pub fn pays_plain(address: Address, lovelace: Int) -> Output {
  Output {
    address,
    value: from_lovelace(lovelace),
    datum: NoDatum,
    reference_script: None,
  }
}
