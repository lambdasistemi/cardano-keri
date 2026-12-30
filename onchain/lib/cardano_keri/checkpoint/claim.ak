//// The check of a claim that a rotation lacks its outgoing quorum (Lean `Suspension`, `suspend`): the signed event is
//// the one the claimed datum records, it is later than the spent checkpoint, and it reveals the committed next keys.
////
//// No datum transition and no roster rule: the model asks neither of a claim, so a claimed rotation may cut a witness
//// that an intermediate rotation added. The signatures and the reveal are the fact policy's, asked for with no
//// witnesses and a witness threshold of zero.

use aiken/builtin
use aiken/collection/list
use aiken/crypto.{blake2b_256}
use cardano/address.{Script, from_script}
use cardano/assets.{PolicyId, quantity_of}
use cardano/transaction.{InlineDatum, OutputReference, Transaction, find_input}
use cardano_keri/checkpoint/advance.{
  AdvanceEventValid, AdvanceEvidence, event_binding,
}
use cardano_keri/checkpoint/datum.{CheckpointLive, ClaimRecorded, KeyStateView}
use cardano_keri/checkpoint/message.{aid_digest}
use cardano_keri/checkpoint/qualified
use cardano_keri/checkpoint/registration.{QualifiedSpelling}
use cardano_keri/checkpoint/split.{fact_name}
use cardano_keri/checkpoint/threshold.{Threshold}

/// The claim being attested: where the spent checkpoint and its successor are, and the claimed rotation as it was
/// signed. `cur_keys` keep their signed spellings; `next_keys`, `wit_cut` and `wit_add` are raw, as in a datum.
pub type ClaimRequest {
  checkpoint_policy: PolicyId,
  spent: OutputReference,
  successor_index: Int,
  sn: Int,
  cur_keys: List<ByteArray>,
  cur_threshold: Threshold,
  next_keys: List<ByteArray>,
  next_threshold: Threshold,
  toad: Int,
  event_bytes: ByteArray,
  wit_cut: List<ByteArray>,
  wit_add: List<ByteArray>,
}

/// The name of the attestation of one claim: the checkpoint, the spent reference and the successor index.
pub fn claim_name(
  checkpoint_policy: PolicyId,
  spent: OutputReference,
  successor_index: Int,
) -> ByteArray {
  let claim: Data = (
    "cardano-keri/claim/v1",
    checkpoint_policy,
    spent,
    successor_index,
  )
  blake2b_256(builtin.serialise_data(claim))
}

pub fn claim_ok(
  event_policy: PolicyId,
  request: ClaimRequest,
  tx: Transaction,
) -> Bool {
  expect Some(input) = find_input(tx.inputs, request.spent)
  expect
    input.output.address.payment_credential == Script(request.checkpoint_policy)
  expect InlineDatum(old_data) = input.output.datum
  // `read` refuses a checkpoint that is already claimed or suspended
  expect CheckpointLive { aid, sn: old_sn, keys: old_keys, .. } = datum.read(
    old_data,
  )
  expect Some(output) = list.at(tx.outputs, request.successor_index)
  expect output.address == from_script(request.checkpoint_policy)
  expect InlineDatum(new_data) = output.datum
  let (_, recorded) = datum.read_recorded(new_data)
  expect ClaimRecorded(claimed) = recorded
  expect Some(digest) = aid_digest(aid)
  expect Some(cur_keys) = qualified.key_payloads(request.cur_keys)
  // the binding reads the thresholds, the next keys, the witness threshold and the sequence number; the witness list
  // and the checkpoint counter do not enter it
  let new = KeyStateView {
    cesr_aid: digest,
    cur_keys,
    cur_threshold: request.cur_threshold,
    next_keys: request.next_keys,
    next_threshold: request.next_threshold,
    witnesses: [],
    toad: request.toad,
    seq: 0,
    native_sn: request.sn,
  }
  let evidence = AdvanceEvidence {
    event_bytes: request.event_bytes,
    wit_cut: request.wit_cut,
    wit_add: request.wit_add,
    ctrl_sigs: [],
    wit_receipts: [],
  }
  and {
    request.sn > old_sn,
    claimed.sn == request.sn,
    claimed.digest == blake2b_256(request.event_bytes),
    event_binding(
      new,
      QualifiedSpelling { aid, cur_keys: request.cur_keys },
      evidence,
    ) == AdvanceEventValid,
    quantity_of(
      tx.mint,
      event_policy,
      fact_name(
        request.event_bytes,
        cur_keys,
        request.cur_threshold,
        [],
        0,
        old_keys.next_keys,
        old_keys.next_threshold,
      ),
    ) == 1,
  }
}
