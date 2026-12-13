//// The test release of the example consumer of the freshness attestation (#731, slice 3a): skeleton, behaviour absent.

use cardano/assets.{PolicyId}
use cardano/transaction.{OutputReference, Transaction}
use cardano_keri/consumer.{Context, Params}

validator consumer_attestation_example_test_release(
  _context: Context,
  _params: Params,
  _attestation_policy: PolicyId,
  _window_minutes: Int,
) {
  spend(
    _datum: Option<Data>,
    _redeemer: Data,
    _self: OutputReference,
    _tx: Transaction,
  ) {
    False
  }

  else(_) {
    fail
  }
}
