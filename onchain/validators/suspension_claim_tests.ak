//// The claim policy on a signed rotation of the two-key log: what it attests, and each check on its own.

use aiken/builtin
use aiken/collection/list
use cardano/address.{Address, from_script, from_verification_key}
use cardano/assets.{PolicyId, add, zero}
use cardano/transaction.{
  InlineDatum, Input, NoDatum, Output, OutputReference, Transaction, placeholder,
}
use cardano_keri/checkpoint/advance.{AdvanceEvidence}
use cardano_keri/checkpoint/advance_split_vectors as sv
use cardano_keri/checkpoint/claim.{ClaimRequest, claim_name}
use cardano_keri/checkpoint/datum.{
  CheckpointDatumV2, Claimed, KeyMaterial, Live, RecordedRotation, Suspended,
  SuspensionClaim,
}
use cardano_keri/checkpoint/qualified
use cardano_keri/checkpoint/split.{SignedFact, signed_name}
use event_attestation
use suspension_claim

const event_policy: PolicyId =
  #"e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1"

const claim_policy: PolicyId =
  #"d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3"

const suspender: ByteArray =
  #"60bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

fn old_live() -> CheckpointDatumV2 {
  datum.read(sv.two_key_old_datum())
}

fn evidence() -> AdvanceEvidence {
  expect e: AdvanceEvidence = sv.two_key_evidence()
  e
}

fn spent() -> OutputReference {
  OutputReference {
    transaction_id: sv.two_key_txid,
    output_index: sv.two_key_index,
  }
}

/// The claim of the rotation the two-key vectors advance with.
fn request() -> ClaimRequest {
  expect Live { sn, keys, .. } = datum.read(sv.two_key_new_datum())
  let e = evidence()
  ClaimRequest {
    checkpoint_policy: sv.checkpoint_policy,
    spent: spent(),
    successor_index: 0,
    sn,
    cur_keys: keys.cur_keys,
    cur_threshold: keys.cur_threshold,
    next_keys: keys.next_keys,
    next_threshold: keys.next_threshold,
    toad: keys.toad,
    event_bytes: e.event_bytes,
    wit_cut: e.wit_cut,
    wit_add: e.wit_add,
  }
}

fn recorded(r: ClaimRequest) -> SuspensionClaim {
  SuspensionClaim {
    suspender,
    sn: r.sn,
    digest: builtin.blake2b_256(r.event_bytes),
    opened_at: 1_800_000_000_000,
    stake: 22_000_000,
  }
}

/// The signed fact the claim asks of the fact policy: no witnesses, threshold zero.
fn fact(old: CheckpointDatumV2) -> SignedFact {
  expect Live { keys: old_keys, .. } = old
  let r = request()
  expect Some(cur_keys) = qualified.key_payloads(r.cur_keys)
  SignedFact {
    event_bytes: r.event_bytes,
    cur_keys,
    cur_threshold: r.cur_threshold,
    witnesses: [],
    toad: 0,
    spent_next_keys: old_keys.next_keys,
    spent_next_threshold: old_keys.next_threshold,
    ctrl_sigs: evidence().ctrl_sigs,
    wit_receipts: [],
  }
}

fn live_data(live: CheckpointDatumV2) -> Data {
  let inner: Data = live
  builtin.constr_data(1, [inner])
}

/// One transaction opening a claim; every test changes one of these.
type Claiming {
  request: ClaimRequest,
  old: Data,
  new: Data,
  input_address: Address,
  output_address: Address,
  fact_name: ByteArray,
  own: List<(ByteArray, Int)>,
}

fn claiming() -> Claiming {
  let r = request()
  Claiming {
    request: r,
    old: sv.two_key_old_datum(),
    new: datum.write_suspension(
      Claimed { live: old_live(), claim: recorded(r) },
    ),
    input_address: from_script(sv.checkpoint_policy),
    output_address: from_script(sv.checkpoint_policy),
    fact_name: signed_name(fact(old_live())),
    own: [(claim_name(sv.checkpoint_policy, spent(), 0), 1)],
  }
}

fn run(c: Claiming) -> Bool {
  let mint = list.foldl(
    c.own,
    add(zero, event_policy, c.fact_name, 1),
    fn(entry, value) {
      let (name, quantity) = entry
      add(value, claim_policy, name, quantity)
    },
  )
  let tx = Transaction {
    ..placeholder,
    inputs: [
      Input {
        output_reference: spent(),
        output: Output {
          address: c.input_address,
          value: assets.from_lovelace(30_000_000),
          datum: InlineDatum(c.old),
          reference_script: None,
        },
      },
    ],
    outputs: [
      Output {
        address: c.output_address,
        value: assets.from_lovelace(52_000_000),
        datum: InlineDatum(c.new),
        reference_script: None,
      },
    ],
    mint,
  }
  let request_data: Data = c.request
  suspension_claim.suspension_claim.mint(
    0,
    event_policy,
    builtin.constr_data(0, [request_data]),
    claim_policy,
    tx,
  )
}

test claim_accepts() {
  run(claiming())
}

test fact_policy_attests_the_fact_with_no_witnesses() {
  let f = fact(old_live())
  let fact_data: Data = f
  let tx = Transaction {
    ..placeholder,
    mint: add(zero, event_policy, signed_name(f), 1),
  }
  event_attestation.event_attestation.mint(
    0,
    builtin.constr_data(0, [builtin.list_data([fact_data])]),
    event_policy,
    tx,
  )
}

/// The spent live record with another sequence number or other keys.
fn altered(sn: Int, keys: KeyMaterial) -> CheckpointDatumV2 {
  when old_live() is {
    Live { aid, epoch, poisoned, frozen, born_at, refund_to, topped_up, .. } ->
      Live {
        aid,
        sn,
        epoch,
        poisoned,
        frozen,
        born_at,
        refund_to,
        topped_up,
        keys,
      }
    _ -> old_live()
  }
}

fn old_keys() -> KeyMaterial {
  expect Live { keys, .. } = old_live()
  keys
}

fn old_sn() -> Int {
  expect Live { sn, .. } = old_live()
  sn
}

/// The claim asks for no roster continuity: here the rotation cuts a witness the spent checkpoint does not list.
test claim_accepts_a_cut_witness_absent_from_the_spent_roster() {
  let keys = old_keys()
  let cut = request().wit_cut
  let witnesses = list.filter(keys.witnesses, fn(w) { !list.has(cut, w) })
  let changed = altered(old_sn(), KeyMaterial { ..keys, witnesses })
  and {
    !list.is_empty(cut),
    witnesses != keys.witnesses,
    run(
      Claiming {
        ..claiming(),
        old: live_data(changed),
        new: datum.write_suspension(
          Claimed { live: changed, claim: recorded(request()) },
        ),
      },
    ),
  }
}

test claim_refuses_a_rotation_not_later_than_the_checkpoint() {
  !run(
    Claiming { ..claiming(), old: live_data(altered(request().sn, old_keys())) },
  )
}

fn with_record(claim: SuspensionClaim) -> Claiming {
  Claiming {
    ..claiming(),
    new: datum.write_suspension(Claimed { live: old_live(), claim }),
  }
}

test claim_refuses_another_recorded_sequence_number() {
  let claim = recorded(request())
  !run(with_record(SuspensionClaim { ..claim, sn: claim.sn + 1 }))
}

test claim_refuses_another_recorded_digest() {
  let claim = recorded(request())
  !run(with_record(SuspensionClaim { ..claim, digest: claim.suspender }))
}

test claim_refuses_a_state_the_event_does_not_bind() {
  let r = request()
  !run(
    Claiming { ..claiming(), request: ClaimRequest { ..r, toad: r.toad - 1 } },
  )
}

test claim_refuses_without_the_fact() {
  !run(Claiming { ..claiming(), fact_name: #"01" })
}

/// The fact is minted against the original next keys; the spent checkpoint commits to others.
test claim_refuses_a_rotation_not_opening_the_committed_next_keys() {
  let keys = old_keys()
  let changed = altered(
    old_sn(),
    KeyMaterial { ..keys, next_keys: list.reverse(keys.next_keys) },
  )
  and {
    list.reverse(keys.next_keys) != keys.next_keys,
    !run(Claiming { ..claiming(), old: live_data(changed) }),
  }
}

test claim_refuses_an_input_outside_the_checkpoint() fail {
  run(Claiming { ..claiming(), input_address: from_verification_key(#"aa") })
}

test claim_refuses_a_successor_outside_the_checkpoint() fail {
  run(Claiming { ..claiming(), output_address: from_verification_key(#"aa") })
}

test claim_refuses_an_ordinary_successor() fail {
  run(Claiming { ..claiming(), new: sv.two_key_old_datum() })
}

test claim_refuses_a_suspended_successor() fail {
  run(
    Claiming {
      ..claiming(),
      new: datum.write_suspension(
        Suspended {
          live: old_live(),
          rotation: RecordedRotation {
            sn: request().sn,
            digest: recorded(request()).digest,
          },
        },
      ),
    },
  )
}

test claim_refuses_an_already_claimed_checkpoint() fail {
  run(Claiming { ..claiming(), old: claiming().new })
}

test claim_refuses_two_of_its_own_asset() {
  let name = claim_name(sv.checkpoint_policy, spent(), 0)
  !run(Claiming { ..claiming(), own: [(name, 2)] })
}

test claim_refuses_another_name_beside_its_own() {
  let name = claim_name(sv.checkpoint_policy, spent(), 0)
  !run(Claiming { ..claiming(), own: [(name, 1), (#"02", 1)] })
}

test claim_refuses_an_asset_named_for_another_successor() {
  let other = claim_name(sv.checkpoint_policy, spent(), 1)
  !run(Claiming { ..claiming(), own: [(other, 1)] })
}

fn burn(quantity: Int) -> Bool {
  suspension_claim.suspension_claim.mint(
    0,
    event_policy,
    builtin.constr_data(1, []),
    claim_policy,
    Transaction {
      ..placeholder,
      mint: add(zero, claim_policy, #"01", quantity),
    },
  )
}

test claim_burns_without_evidence() {
  burn(-1)
}

test claim_burn_refuses_a_mint() {
  !burn(1)
}
