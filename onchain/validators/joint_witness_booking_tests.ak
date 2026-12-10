//// A protected registry enrolls only from a witnessed inception.

use booking_attestation
use cardano/transaction.{Transaction}
use cardano_keri/application/configuration_vectors as cfg
use cardano_keri/checkpoint/registration_vectors as vec
use cardano_keri/testing/booking_attestation_fixture.{
  Inception, attestation_redeemer, booking_of,
}
use cardano_keri/testing/keri_application_connected.{d_reg, hash_proof_policy}
use cardano_keri/testing/keri_application_requests.{
  attestation_policy, joint_config_input, registry,
}

fn attest(tx: Transaction) -> Bool {
  booking_attestation.witnessed_booking.mint(
    hash_proof_policy,
    d_reg,
    attestation_redeemer(tx),
    attestation_policy(),
    tx,
  )
}

fn enroll(inception: Inception) -> Bool {
  let tx = booking_of([inception], [(0, inception)])
  attest(
    Transaction {
      ..tx,
      reference_inputs: [
        joint_config_input(registry(), cfg.checkpoint_credential, 1),
      ],
    },
  )
}

test booking_requires_a_protected_configuration() fail {
  let inception = Inception {
    state: vec.pos_witnessed_datum,
    evidence: vec.pos_witnessed_evidence,
  }
  attest(booking_of([inception], [(0, inception)]))
}

test witnessed_inception_enrolls() {
  enroll(
    Inception {
      state: vec.pos_witnessed_datum,
      evidence: vec.pos_witnessed_evidence,
    },
  )
}

test witnessless_inception_is_ineligible() fail {
  enroll(
    Inception { state: vec.pos_2key_datum, evidence: vec.pos_2key_evidence },
  )
}
