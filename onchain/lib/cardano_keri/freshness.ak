//// The consumer check library of checkpoint freshness (#731).
////
//// The consumer check library of checkpoint freshness (#731). Token name only so far:
//// every verdict is still a refusal.

use aiken/builtin
use aiken/collection/list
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

/// The domain tag of the token name (D1).
pub const attestation_domain: ByteArray =
  "cardano-keri/freshness-attestation/v1"

/// The wallet's window is given in minutes (R20).
pub const milliseconds_per_minute: Int = 60_000

fn keys_data(k: Keys) -> Data {
  builtin.constr_data(
    0,
    [builtin.list_data(list.map(k.digests, builtin.b_data)), k.threshold],
  )
}

/// The D1 record of the facts, as Plutus Data.
pub fn attestation_data(p: PresentedAttestation) -> Data {
  let a = p.attestation
  builtin.constr_data(
    0,
    [
      builtin.b_data(attestation_domain),
      builtin.b_data(p.registry),
      builtin.b_data(p.aid),
      builtin.i_data(a.s),
      builtin.b_data(a.d),
      builtin.i_data(a.ee),
      keys_data(a.k),
      keys_data(a.n),
      builtin.i_data(a.attested_at),
      builtin.i_data(a.count),
    ],
  )
}

/// The canonical serialisation the token name hashes.
pub fn serialise_attestation(p: PresentedAttestation) -> ByteArray {
  builtin.serialise_data(attestation_data(p))
}

/// The name of the token that carries the attestation (D1).
pub fn attestation_name(p: PresentedAttestation) -> ByteArray {
  builtin.blake2b_256(serialise_attestation(p))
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
