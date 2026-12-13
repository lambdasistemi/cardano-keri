//// The attestation minting policy of checkpoint freshness (#731, slice 2).
////
//// SKELETON: refuses everything until the check is written.

use cardano/assets.{PolicyId}
use cardano/transaction.{Transaction}

validator freshness_attestation(
  _state_policy: PolicyId,
  _application_policy: PolicyId,
) {
  mint(_redeemer: Data, _policy_id: PolicyId, _tx: Transaction) {
    False
  }

  else(_) {
    fail
  }
}
