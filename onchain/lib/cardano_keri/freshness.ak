//// The consumer check library of checkpoint freshness (#731).
////
//// STUB for the RED commit: the types and signatures of the library with the
//// behaviour absent. Every verdict is a refusal and every name is empty.

use cardano/assets.{PolicyId}
use cardano/transaction.{Output}

/// Key digests with their threshold, as the version 2 datum's `KeyMaterial` holds them.
pub type Keys {
  digests: List<ByteArray>,
  threshold: Data,
}

/// Lean `Attestation`.
pub type Attestation {
  s: Int,
  d: ByteArray,
  ee: Int,
  k: Keys,
  n: Keys,
  attested_at: Int,
  count: Int,
}

/// The attestation with the registry and the identifier it is for.
pub type PresentedAttestation {
  registry: ByteArray,
  aid: ByteArray,
  attestation: Attestation,
}

/// Lean `Requirement`.
pub type Requirement {
  min_count: Int,
  max_age: Int,
}

/// Lean `Comparison`, with the log entry the latest-event comparison reads.
pub type Comparison {
  Establishment
  LatestEvent { view: Int, said: Option<ByteArray> }
}

/// The refusals of Lean `fresh`.
pub type Refusal {
  NoAttestation
  NotMinted
  NotCheckpointState
  NotLatestEvent
  TooFewWitnesses
  TooOld
}

pub type Verdict {
  Accepted
  Refused(Refusal)
}

pub fn serialise_attestation(_p: PresentedAttestation) -> ByteArray {
  #""
}

pub fn attestation_name(_p: PresentedAttestation) -> ByteArray {
  #""
}

pub fn fresh(
  _policy: PolicyId,
  _registry: ByteArray,
  _requirement: Option<Requirement>,
  _comparison: Comparison,
  _upper: Int,
  _presented: Option<PresentedAttestation>,
  _checkpoint: Data,
  _held: List<Output>,
) -> Verdict {
  Refused(NoAttestation)
}

pub fn wallet_requirement(_window_minutes: Int) -> Requirement {
  Requirement { min_count: -1, max_age: -1 }
}

pub fn wallet_fresh(
  _policy: PolicyId,
  _registry: ByteArray,
  _window_minutes: Int,
  _upper: Int,
  _presented: Option<PresentedAttestation>,
  _checkpoint: Data,
  _held: List<Output>,
) -> Verdict {
  Refused(NoAttestation)
}
