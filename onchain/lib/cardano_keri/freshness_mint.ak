//// The attestation minting policy of checkpoint freshness (#731, slice 2): the Lean `Action.mint` and `Action.burn`
//// (lean/CardanoKeri/Freshness/Machine.lean) over witness-signed key-state replies.
////
//// SKELETON: the types are final, the check is not written yet.

use cardano/assets.{PolicyId}
use cardano/transaction.{Input, OutputReference, ValidityRange}
use cardano_keri/freshness.{PresentedAttestation}

/// What every reply of one transaction states, carried once (D11). Every field is the text keripy writes.
pub type Carried {
  s: ByteArray,
  p: ByteArray,
  d: ByteArray,
  et: ByteArray,
  kt: ByteArray,
  k: List<ByteArray>,
  nt: ByteArray,
  n: List<ByteArray>,
  bt: ByteArray,
  b: List<ByteArray>,
  c: ByteArray,
  ee_s: ByteArray,
  ee_d: ByteArray,
  br: ByteArray,
  ba: ByteArray,
  di: ByteArray,
}

/// What differs per reply (D11): the position of the signing witness in the checkpoint's list and the witness's text in
/// the route, the reply's own digest
/// and date, the first-seen ordinal and date of the state, and the signature.
pub type ReplyParts {
  position: Int,
  witness: ByteArray,
  said: ByteArray,
  dt: ByteArray,
  f: ByteArray,
  adt: ByteArray,
  signature: ByteArray,
}

/// The redeemer of a mint: the registry's seed, the identifier, the facts and the replies.
pub type MintRedeemer {
  seed: OutputReference,
  aid: ByteArray,
  carried: Carried,
  replies: List<ReplyParts>,
}

/// The refusals of Lean `Action.mint`, in the order it checks them, with the clauses that are structural on chain
/// folded as declared (D11, D12), and `MalformedReply` for a reply or a date not in the fixed keripy form (D7).
pub type MintRefusal {
  ExpiredValidity
  NoReplies
  ReplyNotHeld
  DuplicateWitness
  NotCheckpointState
  UnlistedWitness
  FutureDated
  MalformedReply
}

pub type MintVerdict {
  Minted(PresentedAttestation)
  Refused(MintRefusal)
}

/// Lean `Action.mint` over a redeemer, the transaction's reference inputs and its validity range.
pub fn mint_verdict(
  _state_policy: PolicyId,
  _application_policy: PolicyId,
  _redeemer: MintRedeemer,
  _reference_inputs: List<Input>,
  _validity_range: ValidityRange,
) -> MintVerdict {
  Refused(MalformedReply)
}
