//// The validator the measurement of cardano-keri#699 adds to a rotation or a freeze: run as a zero withdrawal inside
//// the transaction, it finds the registry record among the reference inputs by its marker token and checks two fields
//// of its datum. A publish handler lets its credential be registered like the observers'. Not a shipped validator.

use cardano/address.{Credential}
use cardano/certificate.{Certificate}
use cardano/transaction.{Transaction}
use lookup.{Lookup, reads}

validator record_lookup {
  withdraw(lookup: Lookup, _account: Credential, self: Transaction) {
    reads(self.reference_inputs, lookup)
  }

  publish(_redeemer: Data, _certificate: Certificate, _self: Transaction) {
    True
  }

  else(_) {
    fail
  }
}
