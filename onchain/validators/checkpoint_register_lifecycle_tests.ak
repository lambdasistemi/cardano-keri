//// #339 — the register-only checkpoint program writes and reads the version 2
//// datum. Register writes `Live`, Advance rotates it and pays the premium,
//// Convict writes `CheckpointConvicted` and pays out; version 1 is refused.
////
//// Every expected amount below is spelled as arithmetic over the Lean's
//// parameters (`Mc`, `D`, `B`, `P`) and the pool, never read back from the
//// code under test. Each refusal is a transaction identical to an accepted
//// one in every respect but the single thing it is about.

use aiken/builtin
use aiken/collection/list
use aiken/interval.{Finite, Interval, IntervalBound}
use aiken/primitive/bytearray
use cage_context.{input_at, out_ref, owner_vkh, seed_tx_id, spend_context}
use cardano/address.{
  Address, Credential, Script, from_script, from_verification_key,
  with_delegation_key, with_delegation_script,
}
use cardano/assets.{PolicyId, Value, from_asset, from_lovelace, merge, zero}
use cardano/transaction.{
  InlineDatum, Input, NoDatum, Output, OutputReference, ScriptPurpose, Spend,
  Transaction, Withdraw,
}
use cardano_keri/application/action.{Action, SpendAction}
use cardano_keri/application/configuration_vectors as cfg
use cardano_keri/application/row_vectors as rows
use cardano_keri/bounty_commitment.{
  BountyAction, BountyCommitment, BountyCommitmentV1, BountyRevealV1,
  BountyScope, CommitmentFamily, CommitmentParameters, ConvictEntitlement,
  commitment_domain, commitment_hash, commitment_preimage, commitment_schema,
  exact_payout, marker_name,
}
use cardano_keri/checkpoint/advance.{AdvanceEvidence}
use cardano_keri/checkpoint/advance_vectors as advance_vec
use cardano_keri/checkpoint/attest_support.{change_mint}
use cardano_keri/checkpoint/datum.{
  CheckpointClaimed, CheckpointConvicted, CheckpointDatumV2, CheckpointLive,
  CheckpointSuspended, KeyMaterial, KeyStateView, RecordedRotation,
  SuspensionClaim,
}
use cardano_keri/checkpoint/enforcement.{EnforcementEvidence}
use cardano_keri/checkpoint/enforcement_vectors as enforcement_vec
use cardano_keri/checkpoint/entitlement.{
  EnforcementProofV1, enforcement_evidence_digest,
}
use cardano_keri/checkpoint/message.{SpentCheckpoint, qb64_aid}
use cardano_keri/checkpoint/observer.{
  ObserverClaim, ObserverEnvelope, observe_advance, observe_convict,
}
use cardano_keri/checkpoint/refund
use cardano_keri/checkpoint/retired_layout.{retired_layout}
use cardano_keri/checkpoint/spelling_fixture.{qualified_keys}
use cardano_keri/checkpoint/threshold.{Threshold, Unweighted, Weight, Weighted}
use cardano_keri/testing/keri_application_requests.{
  application, reference, return_tx,
}
use cardano_keri/testing/registry_fixture.{
  Nothing, OtherKey, OtherRegistryName, OtherStatePolicy, QuantityTwo,
  RetiredRegisterToken, active_name, application_policy, holding, registry_name,
  representative, staked, state_policy, with_input_token, with_successor_address,
  with_successor_token,
}
use cardano_keri/testing/repayment_fixture.{pays_naming, pays_plain, repays}
use cardano_keri/testing/suspension_terms
use checkpoint_observer
use checkpoint_register
use keri_application

// ---------------------------------------------------------------------
// The deployment these fixtures run under
// ---------------------------------------------------------------------

const network_id: Int = 1

const policy: PolicyId =
  #"cccccccccccccccccccccccccccccccccccccccccccccccccccccccc"

const advance_hash: PolicyId =
  #"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

const enforcement_hash: PolicyId =
  #"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"

const entitlement_hash: PolicyId =
  #"ffffffffffffffffffffffffffffffffffffffffffffffffffffffff"

/// The Lean parameters, as lovelace.
const mc: Int = 5_000_000

const d_reg: Int = 1_000_000_000

const freeze_bond: Int = 5_000_000

const premium: Int = 2_000_000

/// What a live, unfrozen checkpoint holds before its pool.
const floor_unfrozen: Int = 1_010_000_000

/// What a live, frozen checkpoint holds before its pool.
const floor_frozen: Int = 1_005_000_000

/// What a registration carrier holds when the first pool is exactly one
/// premium, the least the Lean accepts (`p.P ≤ pool0`).
const register_carrier: Int = 1_012_000_000

/// The registration's upper validity bound, in POSIX milliseconds.
const registered_at: Int = 1_800_000_000_000

const hunter_pkh: ByteArray =
  #"54545454545454545454545454545454545454545454545454545454"

const refund_pkh: ByteArray =
  #"53535353535353535353535353535353535353535353535353535353"

const refund_stake_pkh: ByteArray =
  #"55555555555555555555555555555555555555555555555555555555"

const convictor: ByteArray =
  #"51515151515151515151515151515151515151515151515151515151"

const other_recipient: ByteArray =
  #"52525252525252525252525252525252525252525252525252525252"

test fixture_amounts_are_the_lean_arithmetic() {
  and {
    floor_unfrozen == mc + d_reg + freeze_bond,
    floor_frozen == mc + d_reg,
    register_carrier == floor_unfrozen + premium,
    bytearray.length(refund_pkh) == 28,
    bytearray.length(refund_stake_pkh) == 28,
    bytearray.length(hunter_pkh) == 28,
    bytearray.length(convictor) == 28,
  }
}

// ---------------------------------------------------------------------
// Wire helpers
// ---------------------------------------------------------------------

/// The ledger bytes of an enterprise key address on the applied network.
fn refund_enterprise_key() -> ByteArray {
  bytearray.concat(#"61", refund_pkh)
}

fn spend_data(index: Int, fields: List<Data>) -> Data {
  builtin.constr_data(index, fields)
}

/// `Advance { payee_output_index, bond: Keep }`.
fn advance_redeemer(payee_output_index: Int) -> Data {
  let index: Data = payee_output_index
  let successor: Data = 0
  spend_data(0, [index, spend_data(0, []), successor])
}

/// `Convict { convictor_pkh, convictor_output_index }`.
fn convict_redeemer(output_index: Int) -> Data {
  let pkh: Data = convictor
  let index: Data = output_index
  spend_data(1, [pkh, index])
}

fn run_spend(redeemer: Data, own_ref: OutputReference, tx: Transaction) -> Bool {
  expect action: checkpoint_register.SpendRedeemer = redeemer
  checkpoint_register.checkpoint_register.spend(
    state_policy(),
    registry_name(),
    advance_hash,
    enforcement_hash,
    entitlement_hash,
    network_id,
    d_reg,
    freeze_bond,
    premium,
    application_policy(),
    suspension_terms.window,
    suspension_terms.stake,
    suspension_terms.treasury_amount,
    suspension_terms.claim_policy,
    None,
    action,
    own_ref,
    tx,
  )
}

fn keys_of(d: KeyStateView) -> KeyMaterial {
  KeyMaterial {
    cur_keys: qualified_keys(d.cur_keys),
    cur_threshold: d.cur_threshold,
    next_keys: d.next_keys,
    next_threshold: d.next_threshold,
    witnesses: d.witnesses,
    toad: d.toad,
  }
}

/// A live version 2 checkpoint for a key state taken from the shared vectors:
/// `sn` is the key state's sequence number and `epoch` its rotation count.
fn live(
  d: KeyStateView,
  poisoned: Bool,
  frozen: Bool,
  refund_to: ByteArray,
) -> CheckpointDatumV2 {
  CheckpointLive {
    aid: qb64_aid(d.cesr_aid),
    sn: d.native_sn,
    epoch: d.seq,
    poisoned,
    frozen,
    born_at: registered_at,
    refund_to,
    topped_up: False,
    keys: keys_of(d),
  }
}

fn convicted(d: KeyStateView) -> CheckpointDatumV2 {
  CheckpointConvicted {
    aid: qb64_aid(d.cesr_aid),
    sn: d.native_sn,
    epoch: d.seq,
  }
}

/// The fields of a `Live` datum, in a record whose fields can be replaced one
/// at a time.
type Parts {
  aid: ByteArray,
  sn: Int,
  epoch: Int,
  poisoned: Bool,
  frozen: Bool,
  born_at: Int,
  refund_to: ByteArray,
  topped_up: Bool,
  keys: KeyMaterial,
}

fn parts(d: CheckpointDatumV2) -> Parts {
  expect  
      CheckpointLive {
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
    = d
  Parts {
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
}

fn from_parts(p: Parts) -> CheckpointDatumV2 {
  CheckpointLive {
    aid: p.aid,
    sn: p.sn,
    epoch: p.epoch,
    poisoned: p.poisoned,
    frozen: p.frozen,
    born_at: p.born_at,
    refund_to: p.refund_to,
    topped_up: p.topped_up,
    keys: p.keys,
  }
}

/// The fields of a `CheckpointConvicted` datum.
type ConvictedParts {
  aid: ByteArray,
  sn: Int,
  epoch: Int,
}

fn convicted_parts(d: CheckpointDatumV2) -> ConvictedParts {
  expect CheckpointConvicted { aid, sn, epoch } = d
  ConvictedParts { aid, sn, epoch }
}

fn from_convicted_parts(p: ConvictedParts) -> CheckpointDatumV2 {
  CheckpointConvicted { aid: p.aid, sn: p.sn, epoch: p.epoch }
}

fn v2_data(d: CheckpointDatumV2) -> Data {
  datum.write(d)
}

fn v1_data(d: KeyStateView) -> Data {
  retired_layout(d)
}

fn token_value(lovelace: Int, name: ByteArray) -> Value {
  from_lovelace(lovelace) |> merge(from_asset(state_policy(), name, 1))
}

fn paid(recipient: ByteArray, lovelace: Int) -> Output {
  Output {
    address: from_verification_key(recipient),
    value: from_lovelace(lovelace),
    datum: NoDatum,
    reference_script: None,
  }
}

// ---------------------------------------------------------------------
// V3 — Advance writes Live.rotated with the premium
// ---------------------------------------------------------------------

const spent: SpentCheckpoint = advance_vec.pos_adv_wit_2key_spent

const created: KeyStateView = advance_vec.pos_adv_wit_2key_created

const adv_evidence: AdvanceEvidence = advance_vec.pos_adv_wit_2key_evidence

fn adv_old_v1() -> KeyStateView {
  KeyStateView {
    cesr_aid: spent.cesr_aid,
    cur_keys: [
      #"bf1145e4449d74e9f09bd6aaffcbcd295f2a82e9fcbb5689c5346b3c274bccbb",
      #"95d507a9923dc62701d5619c117a3cbb8ae91cfe3f99e96cc0ae986cb52b586d",
    ],
    cur_threshold: Unweighted(2),
    next_keys: spent.next_keys,
    next_threshold: spent.next_threshold,
    witnesses: spent.witnesses,
    toad: 2,
    seq: spent.seq,
    native_sn: spent.native_sn,
  }
}

fn adv_old(poisoned: Bool, frozen: Bool) -> CheckpointDatumV2 {
  live(adv_old_v1(), poisoned, frozen, refund_enterprise_key())
}

/// The successor the rotation must write: the rotation's key state, the
/// epoch one higher, no poison, everything else copied.
fn adv_new(frozen: Bool) -> CheckpointDatumV2 {
  live(created, False, frozen, refund_enterprise_key())
}

fn adv_ref() -> OutputReference {
  out_ref(spent.txid, spent.index)
}

fn advance_envelope() -> ObserverEnvelope {
  ObserverEnvelope {
    claim: ObserverClaim {
      action: observe_advance,
      checkpoint_policy: policy,
      own_ref: Some(adv_ref()),
    },
    payload: adv_evidence,
  }
}

/// A rotation: the spent output holds `input_lovelace`, the successor
/// `successor_lovelace`, and `others` follow the successor in the outputs.
fn advance_tx(
  old: Data,
  new: Data,
  input_lovelace: Int,
  successor_lovelace: Int,
  others: List<Output>,
) -> Transaction {
  let own_input = input_at(
    adv_ref(),
    Output {
      address: from_script(policy),
      value: token_value(input_lovelace, active_name(spent.cesr_aid)),
      datum: InlineDatum(old),
      reference_script: None,
    },
  )
  let successor = Output {
    address: from_script(policy),
    value: token_value(successor_lovelace, active_name(spent.cesr_aid)),
    datum: InlineDatum(new),
    reference_script: None,
  }
  let base = spend_context(
    [own_input],
    [],
    [successor, ..others],
    zero,
    [],
    interval.everything,
    0,
  )
  Transaction {
    ..base,
    mint: change_mint(advance_hash, advance_envelope().claim, 0),
  }
}

fn run_advance(payee_output_index: Int, tx: Transaction) -> Bool {
  run_spend(advance_redeemer(payee_output_index), adv_ref(), tx) && checkpoint_observer.observer_advance.withdraw(
    0,
    advance_envelope(),
    0,
    tx,
  )
}

/// An honest rotation of an unfrozen checkpoint holding `pool` above its floor.
fn rotate_unfrozen(
  pool: Int,
  successor_lovelace: Int,
  others: List<Output>,
) -> Bool {
  run_advance(
    1,
    advance_tx(
      v2_data(adv_old(False, False)),
      v2_data(adv_new(False)),
      floor_unfrozen + pool,
      successor_lovelace,
      others,
    ),
  )
}

test advance_pays_the_premium_when_the_pool_covers_it() {
  rotate_unfrozen(
    3_000_000,
    floor_unfrozen + 1_000_000,
    [paid_naming(hunter_pkh, premium, adv_ref())],
  )
}

test advance_pays_the_premium_when_the_pool_equals_it() {
  rotate_unfrozen(
    premium,
    floor_unfrozen,
    [paid_naming(hunter_pkh, premium, adv_ref())],
  )
}

test advance_pays_more_than_the_premium_to_the_payee() {
  rotate_unfrozen(
    3_000_000,
    floor_unfrozen + 1_000_000,
    [paid_naming(hunter_pkh, premium + 5, adv_ref())],
  )
}

test advance_pays_nothing_when_the_pool_is_below_the_premium() {
  rotate_unfrozen(premium - 1, floor_unfrozen + premium - 1, [])
}

test advance_with_an_empty_pool_pays_nothing() {
  rotate_unfrozen(0, floor_unfrozen, [])
}

test advance_clears_the_poison() {
  run_advance(
    1,
    advance_tx(
      v2_data(adv_old(True, False)),
      v2_data(adv_new(False)),
      floor_unfrozen + 3_000_000,
      floor_unfrozen + 1_000_000,
      [paid_naming(hunter_pkh, premium, adv_ref())],
    ),
  )
}

test advance_of_a_frozen_checkpoint_keeps_it_frozen_and_holds_no_bond() {
  run_advance(
    1,
    advance_tx(
      v2_data(adv_old(False, True)),
      v2_data(adv_new(True)),
      floor_frozen + 3_000_000,
      floor_frozen + 1_000_000,
      [paid_naming(hunter_pkh, premium, adv_ref())],
    ),
  )
}

test advance_refuses_a_premium_paid_one_lovelace_short() fail {
  rotate_unfrozen(
    3_000_000,
    floor_unfrozen + 1_000_000,
    [paid_naming(hunter_pkh, premium - 1, adv_ref())],
  )
}

test advance_refuses_a_paid_rotation_that_does_not_debit_the_pool() fail {
  rotate_unfrozen(
    3_000_000,
    floor_unfrozen + 3_000_000,
    [paid_naming(hunter_pkh, premium, adv_ref())],
  )
}

test advance_refuses_a_debit_when_the_pool_is_below_the_premium() fail {
  // Nothing is paid, so nothing may leave: the successor holds the same pool.
  rotate_unfrozen(premium - 1, floor_unfrozen, [])
}

test advance_refuses_a_successor_one_lovelace_above() fail {
  rotate_unfrozen(
    3_000_000,
    floor_unfrozen + 1_000_001,
    [paid_naming(hunter_pkh, premium, adv_ref())],
  )
}

test advance_refuses_a_successor_one_lovelace_below() fail {
  rotate_unfrozen(
    3_000_000,
    floor_unfrozen + 999_999,
    [paid_naming(hunter_pkh, premium, adv_ref())],
  )
}

test advance_refuses_an_input_below_its_floor() fail {
  run_advance(
    1,
    advance_tx(
      v2_data(adv_old(False, False)),
      v2_data(adv_new(False)),
      floor_unfrozen - 1,
      floor_unfrozen - 1,
      [],
    ),
  )
}

test advance_refuses_a_payee_that_is_the_successor_itself() fail {
  run_advance(
    0,
    advance_tx(
      v2_data(adv_old(False, False)),
      v2_data(adv_new(False)),
      floor_unfrozen + 3_000_000,
      floor_unfrozen + 1_000_000,
      [],
    ),
  )
}

test advance_refuses_a_paid_rotation_with_no_payee_output() fail {
  run_advance(
    7,
    advance_tx(
      v2_data(adv_old(False, False)),
      v2_data(adv_new(False)),
      floor_unfrozen + 3_000_000,
      floor_unfrozen + 1_000_000,
      [paid_naming(hunter_pkh, premium, adv_ref())],
    ),
  )
}

fn rotate_into(new: CheckpointDatumV2) -> Bool {
  run_advance(
    1,
    advance_tx(
      v2_data(adv_old(False, False)),
      v2_data(new),
      floor_unfrozen + 3_000_000,
      floor_unfrozen + 1_000_000,
      [paid_naming(hunter_pkh, premium, adv_ref())],
    ),
  )
}

test advance_writes_the_successor_the_tests_below_perturb() {
  rotate_into(adv_new(False))
}

test advance_refuses_a_changed_aid() fail {
  let base = parts(adv_new(False))
  rotate_into(
    from_parts(
      Parts { ..base, aid: qb64_aid(enforcement_vec.fork_convict_tip.cesr_aid) },
    ),
  )
}

test advance_refuses_a_changed_born_at() fail {
  let base = parts(adv_new(False))
  rotate_into(from_parts(Parts { ..base, born_at: registered_at + 1 }))
}

test advance_refuses_a_changed_refund_address() fail {
  let base = parts(adv_new(False))
  rotate_into(
    from_parts(
      Parts { ..base, refund_to: bytearray.concat(#"61", other_recipient) },
    ),
  )
}

test advance_refuses_a_changed_frozen_flag() fail {
  // The successor holds exactly what its own (frozen) facts say, so only the
  // copy rule can refuse it.
  let base = parts(adv_new(False))
  run_advance(
    1,
    advance_tx(
      v2_data(adv_old(False, False)),
      v2_data(from_parts(Parts { ..base, frozen: True })),
      floor_unfrozen + 3_000_000,
      floor_frozen + 1_000_000,
      [paid_naming(hunter_pkh, premium, adv_ref())],
    ),
  )
}

test advance_refuses_a_poisoned_successor() fail {
  let base = parts(adv_new(False))
  rotate_into(from_parts(Parts { ..base, poisoned: True }))
}

test advance_refuses_an_epoch_that_skips() fail {
  let base = parts(adv_new(False))
  rotate_into(from_parts(Parts { ..base, epoch: base.epoch + 1 }))
}

test advance_refuses_a_sequence_number_that_does_not_move() fail {
  let base = parts(adv_new(False))
  rotate_into(from_parts(Parts { ..base, sn: parts(adv_old(False, False)).sn }))
}

test advance_refuses_a_convicted_successor() fail {
  rotate_into(convicted(created))
}

test advance_refuses_a_version_1_successor() fail {
  run_advance(
    1,
    advance_tx(
      v2_data(adv_old(False, False)),
      v1_data(created),
      floor_unfrozen + 3_000_000,
      floor_unfrozen + 1_000_000,
      [paid_naming(hunter_pkh, premium, adv_ref())],
    ),
  )
}

test advance_refuses_a_version_1_input() fail {
  // The accepted paid rotation with the spent datum alone replaced by the
  // version 1 record of the same key state.
  run_advance(
    1,
    advance_tx(
      v1_data(adv_old_v1()),
      v2_data(adv_new(False)),
      floor_unfrozen + 3_000_000,
      floor_unfrozen + 1_000_000,
      [paid_naming(hunter_pkh, premium, adv_ref())],
    ),
  )
}

test advance_refuses_a_convicted_input() fail {
  // The accepted paid rotation with the spent datum alone replaced by the
  // convicted datum of the same key state.
  run_advance(
    1,
    advance_tx(
      v2_data(convicted(adv_old_v1())),
      v2_data(adv_new(False)),
      floor_unfrozen + 3_000_000,
      floor_unfrozen + 1_000_000,
      [paid_naming(hunter_pkh, premium, adv_ref())],
    ),
  )
}

test advance_refuses_a_missing_change_attestation() fail {
  let tx = advance_tx(
    v2_data(adv_old(False, False)),
    v2_data(adv_new(False)),
    floor_unfrozen + 3_000_000,
    floor_unfrozen + 1_000_000,
    [paid_naming(hunter_pkh, premium, adv_ref())],
  )
  run_spend(advance_redeemer(1), adv_ref(), Transaction { ..tx, mint: zero })
}

// ---------------------------------------------------------------------
// V4 V5 — Convict writes CheckpointConvicted and pays out
// ---------------------------------------------------------------------

const commit_policy: PolicyId =
  #"c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0"

const applied_lifetime: Int = 4_321

const applied_deposit: Int = 5_000_000

const commitment_family: CommitmentFamily =
  CommitmentFamily {
    policy: commit_policy,
    parameters: CommitmentParameters {
      network: network_id,
      commit_min_age: 1,
      commitment_lifetime: applied_lifetime,
      commit_deposit: applied_deposit,
    },
  }

const commit_seed_ref: OutputReference =
  OutputReference { transaction_id: seed_tx_id, output_index: 91 }

const commitment_ref: OutputReference =
  OutputReference { transaction_id: seed_tx_id, output_index: 92 }

const commit_nonce: ByteArray =
  #"6e6f6e63656e6f6e63656e6f6e63656e6f6e63656e6f6e63656e6f6e6365000f"

fn commitment_for(
  spent_datum: Data,
  action: BountyAction,
  payee_pkh: ByteArray,
  evidence: EnforcementEvidence,
) -> BountyCommitment {
  let marker = marker_name(commit_seed_ref)
  let (facts, _) = datum.read_recorded(spent_datum)
  expect CheckpointLive { aid, epoch, sn, .. } = facts
  let scope = BountyScope {
    domain: commitment_domain,
    schema: commitment_schema,
    network: network_id,
    checkpoint_policy: policy,
    aid,
    epoch,
    sn,
    action,
    marker,
    commit_upper: 0,
    eligible_after: 1,
    expires_at: applied_lifetime,
  }
  BountyCommitmentV1 {
    scope,
    payee_pkh,
    hash: commitment_hash(
      commitment_preimage(
        scope,
        enforcement_evidence_digest(evidence),
        payee_pkh,
        commit_nonce,
      ),
    ),
    marker,
  }
}

fn commitment_input_at(script: PolicyId, commitment: BountyCommitment) -> Input {
  let BountyCommitmentV1 { marker, .. } = commitment
  let datum: Data = commitment
  input_at(
    commitment_ref,
    Output {
      address: from_script(script),
      value: from_lovelace(applied_deposit)
        |> merge(from_asset(script, marker, 1)),
      datum: InlineDatum(datum),
      reference_script: None,
    },
  )
}

/// Attach the convictor's matured reservation: the validity range reaches the
/// maturity slot, the reservation is spent, its marker burnt, and its deposit
/// returned to the convictor in the last output.
fn with_reservation(
  base: Transaction,
  script: PolicyId,
  commitment: BountyCommitment,
) -> Transaction {
  let BountyCommitmentV1 { marker, payee_pkh, scope, .. } = commitment
  Transaction {
    ..base,
    validity_range: Interval {
      lower_bound: IntervalBound { bound_type: Finite(1), is_inclusive: True },
      upper_bound: IntervalBound {
        bound_type: Finite(scope.expires_at),
        is_inclusive: True,
      },
    },
    inputs: list.concat(base.inputs, [commitment_input_at(script, commitment)]),
    outputs: list.concat(base.outputs, [paid(payee_pkh, applied_deposit)]),
    mint: base.mint |> merge(from_asset(script, marker, -1)),
  }
}

fn reveal_for() -> BountyRevealV1 {
  BountyRevealV1 { commitment_ref, nonce: commit_nonce, refund_index: 0 }
}

fn convict_ref() -> OutputReference {
  out_ref(seed_tx_id, 15)
}

fn convict_envelope(evidence: EnforcementEvidence) -> ObserverEnvelope {
  convict_envelope_naming(convict_ref(), evidence)
}

/// The envelope whose claim names the input `named`.
fn convict_envelope_naming(
  named: OutputReference,
  evidence: EnforcementEvidence,
) -> ObserverEnvelope {
  let payload: Data = EnforcementProofV1 {
    evidence,
    payee_pkh: convictor,
    reveal: reveal_for(),
  }
  ObserverEnvelope {
    claim: ObserverClaim {
      action: observe_convict,
      checkpoint_policy: policy,
      own_ref: Some(named),
    },
    payload,
  }
}

const tip: KeyStateView = enforcement_vec.fork_witnessed_convict_tip

const wire: EnforcementEvidence = enforcement_vec.fork_witnessed_convict_wire

fn tip_name() -> ByteArray {
  active_name(tip.cesr_aid)
}

/// A conviction of the checkpoint holding `input_lovelace`: the outputs are
/// given in order, the reservation's deposit return follows them.
fn convict_tx(
  input_datum: Data,
  input_lovelace: Int,
  outputs: List<Output>,
  mint: Value,
) -> Transaction {
  convict_tx_of(tip, wire, input_datum, input_lovelace, outputs, mint)
}

fn convict_tx_of(
  tip_of: KeyStateView,
  wire_of: EnforcementEvidence,
  input_datum: Data,
  input_lovelace: Int,
  outputs: List<Output>,
  mint: Value,
) -> Transaction {
  convict_tx_naming(
    convict_ref(),
    tip_of,
    wire_of,
    input_datum,
    input_lovelace,
    outputs,
    mint,
  )
}

/// The same, for a conviction of the checkpoint with key state `tip_of`
/// under the evidence `wire_of`.
fn convict_tx_naming(
  named: OutputReference,
  tip_of: KeyStateView,
  wire_of: EnforcementEvidence,
  input_datum: Data,
  input_lovelace: Int,
  outputs: List<Output>,
  mint: Value,
) -> Transaction {
  let own_input = input_at(
    convict_ref(),
    Output {
      address: from_script(policy),
      value: token_value(input_lovelace, active_name(tip_of.cesr_aid)),
      datum: InlineDatum(input_datum),
      reference_script: None,
    },
  )
  let base = spend_context(
    [own_input],
    [],
    outputs,
    mint,
    [],
    interval.everything,
    0,
  )
  let enforcement_credential = Script(enforcement_hash)
  let entitlement_credential = Script(entitlement_hash)
  let observer_redeemer: Data = convict_envelope_naming(named, wire_of)
  with_reservation(
    Transaction {
      ..base,
      withdrawals: [
        Pair(enforcement_credential, 0), Pair(entitlement_credential, 0),
      ],
      redeemers: [
        Pair(Withdraw(enforcement_credential), observer_redeemer),
        Pair(Withdraw(entitlement_credential), observer_redeemer),
      ],
    },
    commit_policy,
    commitment_for(input_datum, ConvictEntitlement, convictor, wire_of),
  )
}

fn run_convict(convictor_output_index: Int, tx: Transaction) -> Bool {
  let envelope = convict_envelope(wire)
  run_spend(convict_redeemer(convictor_output_index), convict_ref(), tx) && checkpoint_observer.observer_enforcement.withdraw(
    0,
    commitment_family,
    envelope,
    0,
    tx,
  ) && checkpoint_observer.observer_entitlement.withdraw(
    0,
    commitment_family,
    envelope,
    0,
    tx,
  )
}

fn convicted_output(datum: Data, lovelace: Int, name: ByteArray) -> Output {
  Output {
    address: from_script(policy),
    value: token_value(lovelace, name),
    datum: InlineDatum(datum),
    reference_script: None,
  }
}

const convict_pool: Int = 3_000_000

/// The honest conviction of an unfrozen checkpoint holding `convict_pool`:
/// the convicted output keeps the token and `Mc`, the convictor receives `D`,
/// the refund address receives `B` and the pool.
fn convict_unfrozen(convicted_datum: Data, outputs: List<Output>) -> Bool {
  convict_unfrozen_from(
    v2_data(live(tip, False, False, refund_enterprise_key())),
    convicted_datum,
    outputs,
  )
}

/// The same conviction of an unfrozen checkpoint, the spent datum given.
fn convict_unfrozen_from(
  input_datum: Data,
  convicted_datum: Data,
  outputs: List<Output>,
) -> Bool {
  run_convict(
    1,
    convict_tx(
      input_datum,
      floor_unfrozen + convict_pool,
      [convicted_output(convicted_datum, mc, tip_name()), ..outputs],
      zero,
    ),
  )
}

fn honest_convicted() -> Data {
  v2_data(convicted(tip))
}

fn honest_payouts() -> List<Output> {
  [
    paid_naming(convictor, d_reg, convict_ref()),
    paid_naming(refund_pkh, freeze_bond + convict_pool, convict_ref()),
  ]
}

test convict_leaves_the_checkpoint_convicted_and_pays_both_parties() {
  convict_unfrozen(honest_convicted(), honest_payouts())
}

test convict_refunds_the_surplus_to_the_refund_address() {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(refund_pkh, freeze_bond + convict_pool + 9, convict_ref()),
    ],
  )
}

test convict_of_a_frozen_checkpoint_refunds_only_the_pool() {
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, True, refund_enterprise_key())),
      floor_frozen + convict_pool,
      [
        convicted_output(honest_convicted(), mc, tip_name()),
        paid_naming(convictor, d_reg, convict_ref()),
        paid_naming(refund_pkh, convict_pool, convict_ref()),
      ],
      zero,
    ),
  )
}

test convict_of_a_poisoned_checkpoint_pays_the_same() {
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, True, False, refund_enterprise_key())),
      floor_unfrozen + convict_pool,
      [convicted_output(honest_convicted(), mc, tip_name())]
        |> list.concat(honest_payouts()),
      zero,
    ),
  )
}

test convict_refunds_a_script_base_address_by_its_ledger_bytes() {
  let refund_to = #"31"
    |> bytearray.concat(refund_pkh)
    |> bytearray.concat(refund_stake_pkh)
  let refund_address = from_script(refund_pkh)
    |> with_delegation_script(refund_stake_pkh)
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, False, refund_to)),
      floor_unfrozen + convict_pool,
      [
        convicted_output(honest_convicted(), mc, tip_name()),
        paid_naming(convictor, d_reg, convict_ref()),
        Output {
          address: refund_address,
          value: from_lovelace(freeze_bond + convict_pool),
          datum: InlineDatum(repays(convict_ref())),
          reference_script: None,
        },
      ],
      zero,
    ),
  )
}

test convict_refunds_a_key_base_address_by_its_ledger_bytes() {
  let refund_to = #"01"
    |> bytearray.concat(refund_pkh)
    |> bytearray.concat(refund_stake_pkh)
  let refund_address = from_verification_key(refund_pkh)
    |> with_delegation_key(refund_stake_pkh)
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, False, refund_to)),
      floor_unfrozen + convict_pool,
      [
        convicted_output(honest_convicted(), mc, tip_name()),
        paid_naming(convictor, d_reg, convict_ref()),
        Output {
          address: refund_address,
          value: from_lovelace(freeze_bond + convict_pool),
          datum: InlineDatum(repays(convict_ref())),
          reference_script: None,
        },
      ],
      zero,
    ),
  )
}

test convict_refuses_a_burnt_token() fail {
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, False, refund_enterprise_key())),
      floor_unfrozen + convict_pool,
      honest_payouts(),
      from_asset(state_policy(), tip_name(), -1),
    ),
  )
}

test convict_refuses_a_token_that_leaves_the_checkpoint_address() fail {
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, False, refund_enterprise_key())),
      floor_unfrozen + convict_pool,
      [
        Output {
          ..convicted_output(honest_convicted(), mc, tip_name()),
          address: from_verification_key(other_recipient),
        },
        ..honest_payouts()
      ],
      zero,
    ),
  )
}

test convict_refuses_a_convicted_output_holding_one_lovelace_more() fail {
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, False, refund_enterprise_key())),
      floor_unfrozen + convict_pool,
      [
        convicted_output(honest_convicted(), mc + 1, tip_name()),
        ..honest_payouts()
      ],
      zero,
    ),
  )
}

test convict_refuses_a_convicted_output_holding_one_lovelace_less() fail {
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, False, refund_enterprise_key())),
      floor_unfrozen + convict_pool,
      [
        convicted_output(honest_convicted(), mc - 1, tip_name()),
        ..honest_payouts()
      ],
      zero,
    ),
  )
}

fn convict_into(datum: CheckpointDatumV2) -> Bool {
  convict_unfrozen(v2_data(datum), honest_payouts())
}

test convict_refuses_a_convicted_datum_of_another_aid() fail {
  let base = convicted_parts(convicted(tip))
  convict_into(
    from_convicted_parts(
      ConvictedParts {
        ..base,
        aid: qb64_aid(enforcement_vec.fork_convict_tip.cesr_aid),
      },
    ),
  )
}

test convict_refuses_a_convicted_datum_with_another_sn() fail {
  let base = convicted_parts(convicted(tip))
  convict_into(from_convicted_parts(ConvictedParts { ..base, sn: base.sn + 1 }))
}

test convict_refuses_a_convicted_datum_with_another_epoch() fail {
  let base = convicted_parts(convicted(tip))
  convict_into(
    from_convicted_parts(ConvictedParts { ..base, epoch: base.epoch + 1 }),
  )
}

/// The earlier convicted layout, with the key material of the convicted
/// checkpoint as a fourth field.
fn convicted_with_keys() -> Data {
  let base = convicted_parts(convicted(tip))
  let key_data: Data = keys_of(tip)
  builtin.constr_data(
    1,
    [
      builtin.constr_data(
        1,
        [
          builtin.b_data(base.aid),
          builtin.i_data(base.sn),
          builtin.i_data(base.epoch),
          key_data,
        ],
      ),
    ],
  )
}

test convict_refuses_a_convicted_datum_that_carries_key_material() fail {
  convict_unfrozen(convicted_with_keys(), honest_payouts())
}

test convict_refuses_a_live_datum_on_the_output() fail {
  convict_into(live(tip, False, False, refund_enterprise_key()))
}

test convict_refuses_a_version_1_datum_on_the_output() fail {
  convict_unfrozen(v1_data(tip), honest_payouts())
}

test convict_refuses_a_convictor_paid_one_lovelace_short() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg - 1, convict_ref()),
      paid_naming(refund_pkh, freeze_bond + convict_pool, convict_ref()),
    ],
  )
}

test convict_refuses_a_convictor_paid_one_lovelace_over() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg + 1, convict_ref()),
      paid_naming(refund_pkh, freeze_bond + convict_pool, convict_ref()),
    ],
  )
}

test convict_refuses_a_refund_one_lovelace_short() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(refund_pkh, freeze_bond + convict_pool - 1, convict_ref()),
    ],
  )
}

test convict_refuses_a_refund_to_another_address() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(other_recipient, freeze_bond + convict_pool, convict_ref()),
    ],
  )
}

test convict_refuses_a_missing_refund() fail {
  convict_unfrozen(
    honest_convicted(),
    [paid_naming(convictor, d_reg, convict_ref())],
  )
}

test convict_refuses_to_pay_the_refund_from_the_convictors_output() fail {
  // The refund address is the convictor's, and the convictor's output holds
  // exactly the deposit: with no other output, only counting the convictor's
  // own output could meet the refund.
  let refund_to = bytearray.concat(#"61", convictor)
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, False, refund_to)),
      floor_unfrozen + convict_pool,
      [
        convicted_output(honest_convicted(), mc, tip_name()),
        paid_naming(convictor, d_reg, convict_ref()),
      ],
      zero,
    ),
  )
}

test convict_refuses_a_mint_of_the_checkpoints_token() fail {
  // The accepted conviction with one more of the representative asset minted.
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, False, refund_enterprise_key())),
      floor_unfrozen + convict_pool,
      [convicted_output(honest_convicted(), mc, tip_name()), ..honest_payouts()],
      representative(tip.cesr_aid, 1),
    ),
  )
}

test advance_refuses_a_mint_of_the_checkpoints_token() fail {
  // The accepted paid rotation with one more of the representative asset
  // minted.
  let base = advance_tx(
    v2_data(adv_old(False, False)),
    v2_data(adv_new(False)),
    floor_unfrozen + 3_000_000,
    floor_unfrozen + 1_000_000,
    [paid_naming(hunter_pkh, premium, adv_ref())],
  )
  run_advance(
    1,
    Transaction { ..base, mint: representative(spent.cesr_aid, 1) },
  )
}

test convict_refuses_a_version_1_input() fail {
  // The accepted conviction with the spent datum alone replaced by the
  // version 1 record of the same key state.
  convict_unfrozen_from(v1_data(tip), honest_convicted(), honest_payouts())
}

test convict_refuses_a_convicted_input() fail {
  // The accepted conviction with the spent datum alone replaced by the
  // convicted datum of the same key state.
  convict_unfrozen_from(
    honest_convicted(),
    honest_convicted(),
    honest_payouts(),
  )
}

// ---------------------------------------------------------------------
// One payee or refund output cannot be counted for two checkpoints
// ---------------------------------------------------------------------

const spent_b: SpentCheckpoint = advance_vec.pos_adv_wit_7key_spent

const created_b: KeyStateView = advance_vec.pos_adv_wit_7key_created

fn rotation_io(
  ref: OutputReference,
  name: ByteArray,
  old: CheckpointDatumV2,
  new: CheckpointDatumV2,
  input_lovelace: Int,
  successor_lovelace: Int,
) -> (Input, Output) {
  (
    input_at(
      ref,
      Output {
        address: from_script(policy),
        value: token_value(input_lovelace, name),
        datum: InlineDatum(v2_data(old)),
        reference_script: None,
      },
    ),
    Output {
      address: from_script(policy),
      value: token_value(successor_lovelace, name),
      datum: InlineDatum(v2_data(new)),
      reference_script: None,
    },
  )
}

// Two checkpoints rotate in one transaction, each with a premium to pay and
// each pointing at the one output that pays a single premium. The advance
// observer is withdrawn once, for the first checkpoint's rotation.
test two_rotations_cannot_share_one_payee_output() fail {
  let ref_b = out_ref(spent_b.txid, 5)
  let old_b_v1 = KeyStateView { ..adv_old_v1(), cesr_aid: spent_b.cesr_aid }
  let (input_a, successor_a) = rotation_io(
    adv_ref(),
    active_name(spent.cesr_aid),
    adv_old(False, False),
    adv_new(False),
    floor_unfrozen + 3_000_000,
    floor_unfrozen + 1_000_000,
  )
  let (input_b, successor_b) = rotation_io(
    ref_b,
    active_name(spent_b.cesr_aid),
    live(old_b_v1, False, False, refund_enterprise_key()),
    live(created_b, False, False, refund_enterprise_key()),
    floor_unfrozen + 3_000_000,
    floor_unfrozen + 1_000_000,
  )
  let base = advance_tx(
    v2_data(adv_old(False, False)),
    v2_data(adv_new(False)),
    floor_unfrozen + 3_000_000,
    floor_unfrozen + 1_000_000,
    [],
  )
  let tx = Transaction {
    ..base,
    inputs: [input_a, input_b],
    outputs: [
      successor_a,
      successor_b,
      paid_naming(hunter_pkh, premium, adv_ref()),
    ],
  }
  run_spend(advance_redeemer(2), adv_ref(), tx) && run_spend(
    advance_redeemer(2),
    ref_b,
    tx,
  ) && checkpoint_observer.observer_advance.withdraw(
    0,
    advance_envelope(),
    0,
    tx,
  )
}

// Two checkpoints are convicted in one transaction with one refund output
// that holds what a single refund requires. The enforcement and entitlement
// observers are withdrawn once, for the first checkpoint's conviction.
test two_convictions_cannot_share_one_refund_output() fail {
  let ref_b = out_ref(seed_tx_id, 16)
  let tip_b = enforcement_vec.fork_convict_tip
  let name_b = active_name(tip_b.cesr_aid)
  let base = convict_tx(
    v2_data(live(tip, False, False, refund_enterprise_key())),
    floor_unfrozen + convict_pool,
    [
      convicted_output(honest_convicted(), mc, tip_name()),
      convicted_output(v2_data(convicted(tip_b)), mc, name_b),
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(refund_pkh, freeze_bond + convict_pool, convict_ref()),
    ],
    zero,
  )
  let input_b = input_at(
    ref_b,
    Output {
      address: from_script(policy),
      value: token_value(floor_unfrozen + convict_pool, name_b),
      datum: InlineDatum(
        v2_data(live(tip_b, False, False, refund_enterprise_key())),
      ),
      reference_script: None,
    },
  )
  let tx = Transaction { ..base, inputs: [input_b, ..base.inputs] }
  let envelope = convict_envelope(wire)
  run_spend(convict_redeemer(2), convict_ref(), tx) && run_spend(
    convict_redeemer(3),
    ref_b,
    tx,
  ) && checkpoint_observer.observer_enforcement.withdraw(
    0,
    commitment_family,
    envelope,
    0,
    tx,
  ) && checkpoint_observer.observer_entitlement.withdraw(
    0,
    commitment_family,
    envelope,
    0,
    tx,
  )
}

// ---------------------------------------------------------------------
// The two observers a conviction composes
// ---------------------------------------------------------------------

fn honest_convict_tx() -> Transaction {
  convict_tx(
    v2_data(live(tip, False, False, refund_enterprise_key())),
    floor_unfrozen + convict_pool,
    [convicted_output(honest_convicted(), mc, tip_name()), ..honest_payouts()],
    zero,
  )
}

fn spend_convict(tx: Transaction) -> Bool {
  run_spend(convict_redeemer(1), convict_ref(), tx)
}

fn with_observers(
  tx: Transaction,
  withdrawals: List<Pair<Credential, Int>>,
  redeemers: List<Pair<ScriptPurpose, Data>>,
) -> Transaction {
  Transaction { ..tx, withdrawals, redeemers }
}

test convict_accepts_paired_observers_with_the_same_envelope() {
  spend_convict(honest_convict_tx())
}

test convict_refuses_a_missing_enforcement_observer() fail {
  let redeemer: Data = convict_envelope(wire)
  let entitlement_credential = Script(entitlement_hash)
  spend_convict(
    with_observers(
      honest_convict_tx(),
      [Pair(entitlement_credential, 0)],
      [Pair(Withdraw(entitlement_credential), redeemer)],
    ),
  )
}

test convict_refuses_a_missing_entitlement_observer() fail {
  let redeemer: Data = convict_envelope(wire)
  let enforcement_credential = Script(enforcement_hash)
  spend_convict(
    with_observers(
      honest_convict_tx(),
      [Pair(enforcement_credential, 0)],
      [Pair(Withdraw(enforcement_credential), redeemer)],
    ),
  )
}

fn spend_with_two_envelopes(
  enforcement_envelope: ObserverEnvelope,
  entitlement_envelope: ObserverEnvelope,
) -> Bool {
  let enforcement_redeemer: Data = enforcement_envelope
  let entitlement_redeemer: Data = entitlement_envelope
  let enforcement_credential = Script(enforcement_hash)
  let entitlement_credential = Script(entitlement_hash)
  spend_convict(
    with_observers(
      honest_convict_tx(),
      [Pair(enforcement_credential, 0), Pair(entitlement_credential, 0)],
      [
        Pair(Withdraw(enforcement_credential), enforcement_redeemer),
        Pair(Withdraw(entitlement_credential), entitlement_redeemer),
      ],
    ),
  )
}

test convict_refuses_paired_observers_with_different_reveals() fail {
  let honest = convict_envelope(wire)
  expect proof: EnforcementProofV1 = honest.payload
  let other_reveal = BountyRevealV1 {
    ..proof.reveal,
    nonce: #"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa01",
  }
  let changed_payload: Data = EnforcementProofV1 {
    ..proof,
    reveal: other_reveal,
  }
  let changed = ObserverEnvelope {
    claim: honest.claim,
    payload: changed_payload,
  }
  expect honest.payload != changed.payload
  spend_with_two_envelopes(honest, changed)
}

// The settlement of a conviction rests on the claim naming the program the spent
// checkpoint sits at: the entitlement observer compares a reservation's
// deployment with it. Both observers carry the same envelope below, so only the
// checkpoint program can refuse a claim that is not about this input.
test convict_refuses_a_claim_naming_another_program() fail {
  let honest = convict_envelope(wire)
  let claiming = ObserverEnvelope {
    claim: ObserverClaim {
      ..honest.claim,
      checkpoint_policy: #"f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0",
    },
    payload: honest.payload,
  }
  spend_with_two_envelopes(claiming, claiming)
}

test convict_refuses_a_claim_naming_another_input() fail {
  let honest = convict_envelope(wire)
  let claiming = ObserverEnvelope {
    claim: ObserverClaim {
      ..honest.claim,
      own_ref: Some(out_ref(seed_tx_id, 78)),
    },
    payload: honest.payload,
  }
  spend_with_two_envelopes(claiming, claiming)
}

test convict_refuses_paired_observers_with_different_evidence() fail {
  let honest = convict_envelope(wire)
  expect proof: EnforcementProofV1 = honest.payload
  let changed_payload: Data = EnforcementProofV1 {
    ..proof,
    evidence: EnforcementEvidence { ..wire, wit_sigs: [] },
  }
  let changed = ObserverEnvelope {
    claim: honest.claim,
    payload: changed_payload,
  }
  expect honest.payload != changed.payload
  spend_with_two_envelopes(honest, changed)
}

test enforcement_observer_accepts_the_witnessed_fork_over_a_live_checkpoint() {
  checkpoint_observer.observer_enforcement.withdraw(
    0,
    commitment_family,
    convict_envelope(wire),
    0,
    honest_convict_tx(),
  )
}

test enforcement_observer_refuses_a_conflict_without_its_witness_receipts() fail {
  let unwitnessed = EnforcementEvidence { ..wire, wit_sigs: [] }
  checkpoint_observer.observer_enforcement.withdraw(
    0,
    commitment_family,
    convict_envelope(unwitnessed),
    0,
    honest_convict_tx(),
  )
}

test enforcement_observer_refuses_a_recorded_event_that_conflicts_with_nothing() fail {
  let honest_tip = enforcement_vec.fork_witnessed_honest_tip
  let honest_wire = enforcement_vec.fork_witnessed_honest_wire
  let tx = convict_tx_of(
    honest_tip,
    honest_wire,
    v2_data(live(honest_tip, False, False, refund_enterprise_key())),
    floor_unfrozen + convict_pool,
    [
      convicted_output(
        v2_data(convicted(honest_tip)),
        mc,
        active_name(honest_tip.cesr_aid),
      ),
      ..honest_payouts()
    ],
    zero,
  )
  checkpoint_observer.observer_enforcement.withdraw(
    0,
    commitment_family,
    convict_envelope(honest_wire),
    0,
    tx,
  )
}

test convict_of_a_frozen_checkpoint_with_an_empty_pool_needs_no_refund_output() {
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, True, refund_enterprise_key())),
      floor_frozen,
      [
        convicted_output(honest_convicted(), mc, tip_name()),
        paid_naming(convictor, d_reg, convict_ref()),
      ],
      zero,
    ),
  )
}

// ---------------------------------------------------------------------
// The observation must name the input being spent
// ---------------------------------------------------------------------

/// An input that is not the checkpoint, carrying the datum a decoy needs.
fn decoy_input(
  ref: OutputReference,
  address: Address,
  datum: Data,
  lovelace: Int,
) -> Input {
  input_at(
    ref,
    Output {
      address,
      value: from_lovelace(lovelace),
      datum: InlineDatum(datum),
      reference_script: None,
    },
  )
}

// The accepted paid rotation of the checkpoint, with one input added that is
// not the checkpoint: a key-address output whose datum is the same live
// checkpoint, and the advance envelope names that input. The evidence is a
// valid rotation of what the decoy declares, so only the comparison between
// the envelope and the spent input can refuse it.
fn decoy_context() -> (Transaction, ObserverEnvelope) {
  let decoy_ref = out_ref(seed_tx_id, 77)
  let decoy = decoy_input(
    decoy_ref,
    from_verification_key(owner_vkh),
    v2_data(adv_old(False, False)),
    floor_unfrozen + 3_000_000,
  )
  let base = advance_tx(
    v2_data(adv_old(False, False)),
    v2_data(adv_new(False)),
    floor_unfrozen + 3_000_000,
    floor_unfrozen + 1_000_000,
    [paid_naming(hunter_pkh, premium, adv_ref())],
  )
  (
    Transaction { ..base, inputs: [decoy, ..base.inputs] },
    ObserverEnvelope {
      claim: ObserverClaim {
        action: observe_advance,
        checkpoint_policy: policy,
        own_ref: Some(decoy_ref),
      },
      payload: adv_evidence,
    },
  )
}

// twin: with the decoy input present and the change asset of the claim about the spent input, the spend accepts
test advance_accepts_with_a_decoy_input_and_its_own_attestation() {
  let (tx, _) = decoy_context()
  run_spend(advance_redeemer(1), adv_ref(), tx)
}

test advance_refuses_an_attestation_of_another_input() fail {
  // the mint field holds the change asset of the claim about the decoy: the spend derives the name from the input it
  // is spending, so the asset does not match
  let (tx, envelope) = decoy_context()
  run_spend(
    advance_redeemer(1),
    adv_ref(),
    Transaction { ..tx, mint: change_mint(advance_hash, envelope.claim, 0) },
  )
}

// The accepted conviction with one input added at the checkpoint address that
// holds no token and declares the same live checkpoint; both observers name it,
// and the checkpoint program refuses an observation of an input it does not spend.
test convict_refuses_an_observation_of_another_input() fail {
  let decoy_ref = out_ref(seed_tx_id, 78)
  let decoy = decoy_input(
    decoy_ref,
    from_script(policy),
    v2_data(live(tip, False, False, refund_enterprise_key())),
    floor_unfrozen + convict_pool,
  )
  let base = convict_tx_naming(
    decoy_ref,
    tip,
    wire,
    v2_data(live(tip, False, False, refund_enterprise_key())),
    floor_unfrozen + convict_pool,
    [convicted_output(honest_convicted(), mc, tip_name()), ..honest_payouts()],
    zero,
  )
  let tx = Transaction { ..base, inputs: [decoy, ..base.inputs] }
  let envelope = convict_envelope_naming(decoy_ref, wire)
  run_spend(convict_redeemer(1), convict_ref(), tx) && checkpoint_observer.observer_enforcement.withdraw(
    0,
    commitment_family,
    envelope,
    0,
    tx,
  ) && checkpoint_observer.observer_entitlement.withdraw(
    0,
    commitment_family,
    envelope,
    0,
    tx,
  )
}

// ---------------------------------------------------------------------
// advance: a checkpoint is recognised by the representative asset of its AID
// (Lean `representativeAsset`) and its successor holds the same asset, once
// ---------------------------------------------------------------------

fn advance_over(tx: Transaction) -> Bool {
  run_advance(1, tx)
}

fn advance_base() -> Transaction {
  advance_tx(
    v2_data(adv_old(False, False)),
    v2_data(adv_new(False)),
    floor_unfrozen + premium - 1,
    floor_unfrozen + premium - 1,
    [],
  )
}

test advance_accepts_an_input_holding_the_representative_asset() {
  advance_over(
    with_input_token(advance_base(), representative(spent.cesr_aid, 1)),
  )
}

test advance_refuses_an_input_holding_no_token() fail {
  advance_over(
    with_input_token(advance_base(), holding(Nothing, spent.cesr_aid, policy)),
  )
}

test advance_refuses_an_input_holding_the_asset_of_another_state_policy() fail {
  advance_over(
    with_input_token(
      advance_base(),
      holding(OtherStatePolicy, spent.cesr_aid, policy),
    ),
  )
}

test advance_refuses_an_input_holding_the_asset_of_another_registry_name() fail {
  advance_over(
    with_input_token(
      advance_base(),
      holding(OtherRegistryName, spent.cesr_aid, policy),
    ),
  )
}

test advance_refuses_an_input_holding_the_asset_of_another_key() fail {
  advance_over(
    with_input_token(advance_base(), holding(OtherKey, spent.cesr_aid, policy)),
  )
}

test advance_refuses_an_input_holding_two_of_the_representative_asset() fail {
  advance_over(
    with_input_token(
      advance_base(),
      holding(QuantityTwo, spent.cesr_aid, policy),
    ),
  )
}

test advance_accepts_a_successor_holding_the_representative_asset() {
  advance_over(
    with_successor_token(advance_base(), representative(spent.cesr_aid, 1)),
  )
}

test advance_refuses_a_successor_holding_no_token() fail {
  advance_over(
    with_successor_token(
      advance_base(),
      holding(Nothing, spent.cesr_aid, policy),
    ),
  )
}

test advance_refuses_a_successor_holding_two_of_the_representative_asset() fail {
  advance_over(
    with_successor_token(
      advance_base(),
      holding(QuantityTwo, spent.cesr_aid, policy),
    ),
  )
}

test advance_refuses_a_successor_holding_the_asset_of_another_key() fail {
  advance_over(
    with_successor_token(
      advance_base(),
      holding(OtherKey, spent.cesr_aid, policy),
    ),
  )
}

test advance_refuses_a_successor_holding_the_asset_of_another_state_policy() fail {
  advance_over(
    with_successor_token(
      advance_base(),
      holding(OtherStatePolicy, spent.cesr_aid, policy),
    ),
  )
}

test advance_refuses_a_checkpoint_that_holds_only_the_retired_register_token() fail {
  let retired = holding(RetiredRegisterToken, spent.cesr_aid, policy)
  advance_over(
    with_successor_token(with_input_token(advance_base(), retired), retired),
  )
}

test advance_refuses_a_successor_at_a_staked_address() fail {
  advance_over(with_successor_address(advance_base(), staked(policy)))
}

// ---------------------------------------------------------------------
// convict: a checkpoint is recognised by the representative asset of its AID
// (Lean `representativeAsset`) and its successor holds the same asset, once
// ---------------------------------------------------------------------

fn convict_over(tx: Transaction) -> Bool {
  run_convict(1, tx)
}

fn convict_base() -> Transaction {
  convict_tx(
    v2_data(live(tip, False, False, refund_enterprise_key())),
    floor_unfrozen + convict_pool,
    [convicted_output(honest_convicted(), mc, tip_name()), ..honest_payouts()],
    zero,
  )
}

test convict_accepts_an_input_holding_the_representative_asset() {
  convict_over(
    with_input_token(convict_base(), representative(tip.cesr_aid, 1)),
  )
}

test convict_refuses_an_input_holding_no_token() fail {
  convict_over(
    with_input_token(convict_base(), holding(Nothing, tip.cesr_aid, policy)),
  )
}

test convict_refuses_an_input_holding_the_asset_of_another_state_policy() fail {
  convict_over(
    with_input_token(
      convict_base(),
      holding(OtherStatePolicy, tip.cesr_aid, policy),
    ),
  )
}

test convict_refuses_an_input_holding_the_asset_of_another_registry_name() fail {
  convict_over(
    with_input_token(
      convict_base(),
      holding(OtherRegistryName, tip.cesr_aid, policy),
    ),
  )
}

test convict_refuses_an_input_holding_the_asset_of_another_key() fail {
  convict_over(
    with_input_token(convict_base(), holding(OtherKey, tip.cesr_aid, policy)),
  )
}

test convict_refuses_an_input_holding_two_of_the_representative_asset() fail {
  convict_over(
    with_input_token(convict_base(), holding(QuantityTwo, tip.cesr_aid, policy)),
  )
}

test convict_accepts_a_successor_holding_the_representative_asset() {
  convict_over(
    with_successor_token(convict_base(), representative(tip.cesr_aid, 1)),
  )
}

test convict_refuses_a_successor_holding_no_token() fail {
  convict_over(
    with_successor_token(convict_base(), holding(Nothing, tip.cesr_aid, policy)),
  )
}

test convict_refuses_a_successor_holding_two_of_the_representative_asset() fail {
  convict_over(
    with_successor_token(
      convict_base(),
      holding(QuantityTwo, tip.cesr_aid, policy),
    ),
  )
}

test convict_refuses_a_successor_holding_the_asset_of_another_key() fail {
  convict_over(
    with_successor_token(
      convict_base(),
      holding(OtherKey, tip.cesr_aid, policy),
    ),
  )
}

test convict_refuses_a_successor_holding_the_asset_of_another_state_policy() fail {
  convict_over(
    with_successor_token(
      convict_base(),
      holding(OtherStatePolicy, tip.cesr_aid, policy),
    ),
  )
}

test convict_refuses_a_checkpoint_that_holds_only_the_retired_register_token() fail {
  let retired = holding(RetiredRegisterToken, tip.cesr_aid, policy)
  convict_over(
    with_successor_token(with_input_token(convict_base(), retired), retired),
  )
}

test convict_refuses_a_successor_at_a_staked_address() fail {
  convict_over(with_successor_address(convict_base(), staked(policy)))
}

// ---- the prior declaration authorizes at its exact member width -------------------------------------------------------

fn rotate_from(old: KeyStateView) -> Bool {
  run_advance(
    1,
    advance_tx(
      v2_data(live(old, False, False, refund_enterprise_key())),
      v2_data(adv_new(False)),
      floor_unfrozen + 3_000_000,
      floor_unfrozen + 1_000_000,
      [paid_naming(hunter_pkh, premium, adv_ref())],
    ),
  )
}

fn whole_clauses() -> Threshold {
  Weighted([[Weight { num: 1, den: 1 }], [Weight { num: 1, den: 1 }]])
}

/// Two whole-weight clauses over three commitments: width two, three commitments.
test advance_refuses_a_partial_width_prior_declaration() fail {
  rotate_from(
    KeyStateView {
      ..adv_old_v1(),
      next_keys: list.concat(
        spent.next_keys,
        [#"0909090909090909090909090909090909090909090909090909090909090909"],
      ),
      next_threshold: whole_clauses(),
    },
  )
}

/// The matched control: the same clauses over exactly two commitments.
test advance_accepts_an_exact_width_prior_declaration() {
  rotate_from(
    KeyStateView {
      ..adv_old_v1(),
      next_keys: spent.next_keys,
      next_threshold: whole_clauses(),
    },
  )
}

// ---------------------------------------------------------------------
// #757 — one output cannot pay the refund of two spent inputs
//
// The reproduced transaction convicts a checkpoint and returns an expired
// request whose refund addresses are the same address. Before the repayment
// datum, one output to that address of the larger amount satisfied both
// checks. With it a refund is paid by outputs whose inline datum names the
// spent input it repays, and each check counts only its own. The two
// validators are run over one transaction, the way the ledger runs them: the
// checkpoint validator for the convicted input, the application validator for
// the returned request. The verdicts come from the Lean (`FlowPaid`,
// `moneyRouted`); the datum is spelled in `repayment_fixture`, byte for byte.
// ---------------------------------------------------------------------

fn app_run_mint(actions: List<Action>, tx: Transaction) -> Bool {
  keri_application.keri_application.mint(
    cfg.state_hash,
    rows.attestation_hash,
    rows.minimum_deposit,
    rows.initial_floor,
    rows.network_id,
    rows.checkpoint_minimum_ada,
    rows.termination_carrier,
    actions,
    application(),
    tx,
  )
}

fn app_run_spend(
  action: SpendAction,
  input: OutputReference,
  tx: Transaction,
) -> Bool {
  keri_application.keri_application.spend(
    cfg.state_hash,
    rows.attestation_hash,
    rows.minimum_deposit,
    rows.initial_floor,
    rows.network_id,
    rows.checkpoint_minimum_ada,
    rows.termination_carrier,
    None,
    action,
    input,
    tx,
  )
}

fn application_accepts(tx: Transaction) -> Bool {
  keri_application_requests.accepts(app_run_mint, app_run_spend, tx)
}

/// The refund address of both the conviction and the return.
fn shared_address() -> Address {
  rows.refund_address
}

fn request_ref() -> OutputReference {
  reference(60)
}

/// What the conviction owes the refund address: the freeze bond and the pool.
const conviction_refund: Int = 8_000_000

/// What the return owes the same address: the request less its tip.
const return_refund: Int = 17

/// The conviction of the checkpoint (whose refund address is the shared
/// address) and the return of the expired request in one transaction: the
/// convicted output, the convictor's output, then `payouts`.
fn reproduced(convictor_output: Output, payouts: List<Output>) -> Transaction {
  expect Some(refund_to) = refund.ledger_bytes(network_id, shared_address())
  let convict = convict_tx(
    v2_data(live(tip, False, False, refund_to)),
    floor_unfrozen + convict_pool,
    [
      convicted_output(honest_convicted(), mc, tip_name()),
      convictor_output,
      ..payouts
    ],
    zero,
  )
  let ret = return_tx(keri_application_requests.returned())
  Transaction {
    ..convict,
    inputs: list.concat(convict.inputs, ret.inputs),
    mint: merge(convict.mint, ret.mint),
    reference_inputs: list.concat(
      convict.reference_inputs,
      ret.reference_inputs,
    ),
    validity_range: ret.validity_range,
    redeemers: list.concat(convict.redeemers, ret.redeemers),
  }
}

fn convictor_untagged() -> Output {
  pays_plain(from_verification_key(convictor), d_reg)
}

fn convictor_tagged() -> Output {
  pays_naming(from_verification_key(convictor), d_reg, convict_ref())
}

fn checkpoint_accepts(tx: Transaction) -> Bool {
  run_convict(1, tx)
}

/// The control: the repair does not refuse everything. The conviction and the
/// return each paid by an output naming its own input are accepted by both
/// validators.
test the_full_sum_with_each_output_naming_its_input_is_accepted() {
  let tx = reproduced(
    convictor_tagged(),
    [
      pays_naming(shared_address(), conviction_refund, convict_ref()),
      pays_naming(shared_address(), return_refund, request_ref()),
    ],
  )
  checkpoint_accepts(tx) && application_accepts(tx)
}

/// The transaction the first stage reproduced: the conviction's refund and the
/// return's refund to one address, paid by one output of the larger amount,
/// no datum on any payout. Accepted by the earlier validators; refused by the
/// checkpoint validator now (it refuses by failing, as every `expect` guard
/// of the validator does).
test the_reproduced_transaction_is_refused() fail {
  let tx = reproduced(
    convictor_untagged(),
    [pays_plain(shared_address(), conviction_refund)],
  )
  checkpoint_accepts(tx) && application_accepts(tx)
}

/// The single output names the request: the return is paid.
test one_output_naming_the_request_pays_the_return() {
  application_accepts(
    reproduced(
      convictor_tagged(),
      [pays_naming(shared_address(), conviction_refund, request_ref())],
    ),
  )
}

/// The single output names the request: the conviction is not paid.
test one_output_naming_the_request_does_not_pay_the_conviction() fail {
  checkpoint_accepts(
    reproduced(
      convictor_tagged(),
      [pays_naming(shared_address(), conviction_refund, request_ref())],
    ),
  )
}

/// The single output names the checkpoint: the conviction is paid.
test one_output_naming_the_checkpoint_pays_the_conviction() {
  checkpoint_accepts(
    reproduced(
      convictor_tagged(),
      [pays_naming(shared_address(), conviction_refund, convict_ref())],
    ),
  )
}

/// The single output names the checkpoint: the return is not paid.
test one_output_naming_the_checkpoint_does_not_pay_the_return() {
  !application_accepts(
    reproduced(
      convictor_tagged(),
      [pays_naming(shared_address(), conviction_refund, convict_ref())],
    ),
  )
}

/// One output of the sum of both owed amounts pays only the input it names:
/// naming the checkpoint, the conviction is paid and the return is not.
test one_output_of_the_sum_naming_the_checkpoint_pays_only_the_conviction() {
  let tx = reproduced(
    convictor_tagged(),
    [
      pays_naming(
        shared_address(),
        conviction_refund + return_refund,
        convict_ref(),
      ),
    ],
  )
  checkpoint_accepts(tx) && !application_accepts(tx)
}

/// Naming the request, the return is paid and the conviction is not.
test one_output_of_the_sum_naming_the_request_pays_only_the_return() {
  application_accepts(
    reproduced(
      convictor_tagged(),
      [
        pays_naming(
          shared_address(),
          conviction_refund + return_refund,
          request_ref(),
        ),
      ],
    ),
  )
}

test one_output_of_the_sum_naming_the_request_does_not_pay_the_conviction() fail {
  checkpoint_accepts(
    reproduced(
      convictor_tagged(),
      [
        pays_naming(
          shared_address(),
          conviction_refund + return_refund,
          request_ref(),
        ),
      ],
    ),
  )
}

/// Untagged payments in full pay neither input: the conviction is refused.
test untagged_payments_in_full_do_not_pay_the_conviction() fail {
  checkpoint_accepts(
    reproduced(
      convictor_untagged(),
      [
        pays_plain(shared_address(), conviction_refund),
        pays_plain(shared_address(), return_refund),
      ],
    ),
  )
}

/// Untagged payments in full pay neither input: the return is refused.
test untagged_payments_in_full_do_not_pay_the_return() {
  !application_accepts(
    reproduced(
      convictor_untagged(),
      [
        pays_plain(shared_address(), conviction_refund),
        pays_plain(shared_address(), return_refund),
      ],
    ),
  )
}

// ---------------------------------------------------------------------
// #757 — every payment of a checkpoint spend names the checkpoint it repays
// ---------------------------------------------------------------------

/// An output paying the key `recipient` that names `ref`.
fn paid_naming(
  recipient: ByteArray,
  lovelace: Int,
  ref: OutputReference,
) -> Output {
  pays_naming(from_verification_key(recipient), lovelace, ref)
}

/// The honest payouts of the conviction, each naming the convicted checkpoint:
/// the convictor receives `D`, the refund address `B` and the pool.
fn tagged_payouts() -> List<Output> {
  [
    paid_naming(convictor, d_reg, convict_ref()),
    paid_naming(refund_pkh, freeze_bond + convict_pool, convict_ref()),
  ]
}

test convict_pays_by_outputs_naming_the_checkpoint() {
  convict_unfrozen(honest_convicted(), tagged_payouts())
}

test convict_refunds_the_surplus_by_an_output_naming_the_checkpoint() {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(refund_pkh, freeze_bond + convict_pool + 9, convict_ref()),
    ],
  )
}

test convict_accepts_a_refund_split_over_outputs_naming_the_checkpoint() {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(refund_pkh, freeze_bond, convict_ref()),
      paid_naming(refund_pkh, convict_pool, convict_ref()),
    ],
  )
}

test convict_of_a_frozen_checkpoint_pays_the_pool_by_an_output_naming_it() {
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, True, refund_enterprise_key())),
      floor_frozen + convict_pool,
      [
        convicted_output(honest_convicted(), mc, tip_name()),
        paid_naming(convictor, d_reg, convict_ref()),
        paid_naming(refund_pkh, convict_pool, convict_ref()),
      ],
      zero,
    ),
  )
}

// ---------------------------------------------------------------------
// Conviction of a claimed and of a suspended checkpoint
// ---------------------------------------------------------------------

const claim_stake: Int = 22_000_000

fn claim_of(suspender: ByteArray) -> SuspensionClaim {
  SuspensionClaim {
    suspender,
    sn: tip.native_sn + 1,
    digest: #"0000000000000000000000000000000000000000000000000000000000000014",
    opened_at: registered_at,
    stake: claim_stake,
  }
}

fn hunter_address() -> ByteArray {
  bytearray.concat(#"61", hunter_pkh)
}

fn claimed_by(suspender: ByteArray) -> Data {
  datum.write_suspension(
    CheckpointClaimed {
      live: live(tip, False, False, refund_enterprise_key()),
      claim: claim_of(suspender),
    },
  )
}

/// The stake of a claim returned: an output naming the spent checkpoint by the repayment datum, as every payment of
/// the conviction does (Lean `SFlowPaid`).
fn returned(
  recipient: ByteArray,
  lovelace: Int,
  spent: OutputReference,
) -> Output {
  paid_naming(recipient, lovelace, spent)
}

/// The stake returned in the bare reference datum the checkpoint validator once accepted.
fn returned_bare(
  recipient: ByteArray,
  lovelace: Int,
  spent: OutputReference,
) -> Output {
  let reference: Data = spent
  Output { ..paid(recipient, lovelace), datum: InlineDatum(reference) }
}

/// The same transaction naming every script it runs: this spend, the two
/// observers, the reservation spend and the marker burn, and `more` besides.
fn naming_scripts(base: Transaction, more: List<Data>) -> Transaction {
  let nothing: Data = 0
  Transaction {
    ..base,
    redeemers: list.concat(
      base.redeemers,
      [
        Pair(Spend(convict_ref()), nothing),
        Pair(Spend(commitment_ref), nothing),
        Pair(transaction.Mint(commit_policy), nothing),
        ..list.map(more, fn(m) { Pair(transaction.Mint(#"01"), m) })
      ],
    ),
  }
}

/// A conviction of the claimed checkpoint, the outputs after the convicted one
/// given; `more` adds redeemers.
fn convict_claimed(
  input_datum: Data,
  outputs: List<Output>,
  more: List<Data>,
) -> Bool {
  run_convict(
    1,
    naming_scripts(
      convict_tx(
        input_datum,
        floor_unfrozen + convict_pool + claim_stake,
        [convicted_output(honest_convicted(), mc, tip_name()), ..outputs],
        zero,
      ),
      more,
    ),
  )
}

fn claimed_payouts(stake_output: Output) -> List<Output> {
  list.concat(honest_payouts(), [stake_output])
}

test convict_of_a_claimed_checkpoint_returns_the_stake_to_the_claimant() {
  convict_claimed(
    claimed_by(hunter_address()),
    claimed_payouts(returned(hunter_pkh, claim_stake, convict_ref())),
    [],
  )
}

test convict_of_a_claimed_checkpoint_refuses_a_missing_stake_output() fail {
  convict_claimed(claimed_by(hunter_address()), honest_payouts(), [])
}

test convict_of_a_claimed_checkpoint_refuses_a_stake_one_lovelace_short() fail {
  convict_claimed(
    claimed_by(hunter_address()),
    claimed_payouts(returned(hunter_pkh, claim_stake - 1, convict_ref())),
    [],
  )
}

test convict_of_a_claimed_checkpoint_refuses_a_stake_paid_to_another() fail {
  convict_claimed(
    claimed_by(hunter_address()),
    claimed_payouts(returned(other_recipient, claim_stake, convict_ref())),
    [],
  )
}

test convict_of_a_claimed_checkpoint_refuses_a_stake_output_naming_nothing() fail {
  convict_claimed(
    claimed_by(hunter_address()),
    claimed_payouts(paid(hunter_pkh, claim_stake)),
    [],
  )
}

test convict_of_a_claimed_checkpoint_refuses_a_stake_output_naming_another_spend() fail {
  convict_claimed(
    claimed_by(hunter_address()),
    claimed_payouts(returned(hunter_pkh, claim_stake, commitment_ref)),
    [],
  )
}

test convict_of_a_claimed_checkpoint_refuses_a_stake_in_the_bare_reference_datum() fail {
  convict_claimed(
    claimed_by(hunter_address()),
    claimed_payouts(returned_bare(hunter_pkh, claim_stake, convict_ref())),
    [],
  )
}

/// A claimant who is the refund address is owed the stake and the refund together (Lean `SFlowPaid` sums what an
/// address is owed): one output naming the checkpoint can pay both.
test convict_of_a_claimed_checkpoint_pays_a_claimant_who_is_the_refund_address_in_one_output() {
  convict_claimed(
    claimed_by(bytearray.concat(#"61", refund_pkh)),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(
        refund_pkh,
        claim_stake + freeze_bond + convict_pool,
        convict_ref(),
      ),
    ],
    [],
  )
}

test convict_of_a_claimed_checkpoint_refuses_a_claimant_who_is_the_refund_address_paid_one_lovelace_short() fail {
  convict_claimed(
    claimed_by(bytearray.concat(#"61", refund_pkh)),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(
        refund_pkh,
        claim_stake + freeze_bond + convict_pool - 1,
        convict_ref(),
      ),
    ],
    [],
  )
}

test convict_of_a_claimed_checkpoint_pays_a_claimant_who_is_the_refund_address() {
  convict_claimed(
    claimed_by(bytearray.concat(#"61", refund_pkh)),
    claimed_payouts(returned(refund_pkh, claim_stake, convict_ref())),
    [],
  )
}

test convict_of_a_claimed_checkpoint_refuses_a_sixth_script() fail {
  let nothing: Data = 0
  convict_claimed(
    claimed_by(hunter_address()),
    claimed_payouts(returned(hunter_pkh, claim_stake, convict_ref())),
    [nothing],
  )
}

test convict_refuses_one_output_paying_the_convictor_and_a_refund_address_that_is_the_convictor() fail {
  convict_unfrozen_from(
    v2_data(live(tip, False, False, bytearray.concat(#"61", convictor))),
    honest_convicted(),
    [paid_naming(convictor, d_reg, convict_ref())],
  )
}

test convict_of_a_claimed_checkpoint_refuses_a_stake_that_the_convictor_output_would_pay() fail {
  convict_claimed(
    claimed_by(bytearray.concat(#"61", convictor)),
    honest_payouts(),
    [],
  )
}

fn suspended_tip() -> Data {
  datum.write_suspension(
    CheckpointSuspended {
      live: live(tip, False, False, refund_enterprise_key()),
      rotation: RecordedRotation {
        sn: tip.native_sn + 1,
        digest: claim_of(hunter_address()).digest,
      },
    },
  )
}

/// A conviction of the suspended checkpoint, which holds no freeze bond.
fn convict_suspended(refund: Int) -> Bool {
  run_convict(
    1,
    convict_tx(
      suspended_tip(),
      floor_frozen + convict_pool,
      [
        convicted_output(honest_convicted(), mc, tip_name()),
        paid_naming(convictor, d_reg, convict_ref()),
        paid_naming(refund_pkh, refund, convict_ref()),
      ],
      zero,
    ),
  )
}

/// The payouts of the earlier validators: no datum on any of them.
test convict_refuses_payouts_that_name_nothing() fail {
  convict_unfrozen(
    honest_convicted(),
    [paid(convictor, d_reg), paid(refund_pkh, freeze_bond + convict_pool)],
  )
}

test convict_refuses_a_convictor_payout_that_names_nothing() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid(convictor, d_reg),
      paid_naming(refund_pkh, freeze_bond + convict_pool, convict_ref()),
    ],
  )
}

test convict_refuses_a_refund_that_names_nothing() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid(refund_pkh, freeze_bond + convict_pool),
    ],
  )
}

test convict_refuses_a_refund_that_names_another_input() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(refund_pkh, freeze_bond + convict_pool, request_ref()),
    ],
  )
}

test convict_refuses_a_convictor_payout_that_names_another_input() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, request_ref()),
      paid_naming(refund_pkh, freeze_bond + convict_pool, convict_ref()),
    ],
  )
}

/// Half of the refund by an output naming the checkpoint, the rest by an
/// output that names nothing: only the first half counts.
test convict_refuses_a_refund_half_of_which_names_nothing() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(refund_pkh, freeze_bond, convict_ref()),
      paid(refund_pkh, convict_pool),
    ],
  )
}

/// The refund of the earlier validators, split over outputs naming the request
/// and the checkpoint: the output naming the request does not count.
test convict_refuses_a_refund_half_of_which_names_the_request() fail {
  convict_unfrozen(
    honest_convicted(),
    [
      paid_naming(convictor, d_reg, convict_ref()),
      paid_naming(refund_pkh, freeze_bond, convict_ref()),
      paid_naming(refund_pkh, convict_pool, request_ref()),
    ],
  )
}

/// A refund of nothing needs no output: the frozen checkpoint with an empty
/// pool owes the refund address nothing, and the convictor's payout names the
/// checkpoint.
test convict_of_a_frozen_empty_pool_owes_no_refund_and_names_the_checkpoint() {
  run_convict(
    1,
    convict_tx(
      v2_data(live(tip, False, True, refund_enterprise_key())),
      floor_frozen,
      [
        convicted_output(honest_convicted(), mc, tip_name()),
        paid_naming(convictor, d_reg, convict_ref()),
      ],
      zero,
    ),
  )
}

test advance_pays_the_premium_to_an_output_naming_the_checkpoint() {
  rotate_unfrozen(
    3_000_000,
    floor_unfrozen + 1_000_000,
    [paid_naming(hunter_pkh, premium, adv_ref())],
  )
}

test advance_refuses_a_premium_payee_that_names_nothing() fail {
  rotate_unfrozen(
    3_000_000,
    floor_unfrozen + 1_000_000,
    [paid(hunter_pkh, premium)],
  )
}

test advance_refuses_a_premium_payee_that_names_another_input() fail {
  rotate_unfrozen(
    3_000_000,
    floor_unfrozen + 1_000_000,
    [paid_naming(hunter_pkh, premium, request_ref())],
  )
}

/// The bounty commitment's own refund is an exact, datum-free payout to its
/// payee (`exact_payout`). The convictor's payout names the checkpoint, so one
/// output cannot be both the convictor's payout and the commitment's refund,
/// even when the two amounts are equal: the control is the same output with no
/// datum, which the commitment's check accepts.
test a_tagged_convictor_payout_is_not_the_commitments_refund() {
  let plain = convict_tx(
    v2_data(live(tip, False, False, refund_enterprise_key())),
    floor_unfrozen + convict_pool,
    [paid(convictor, d_reg)],
    zero,
  )
  let tagged = Transaction {
    ..plain,
    outputs: [paid_naming(convictor, d_reg, convict_ref())],
  }
  exact_payout(
    Transaction { ..plain, outputs: [paid(convictor, d_reg)] },
    0,
    convictor,
    d_reg,
  ) && !exact_payout(tagged, 0, convictor, d_reg)
}

test convict_of_a_suspended_checkpoint_refunds_only_the_pool() {
  convict_suspended(convict_pool)
}

test convict_of_a_suspended_checkpoint_refuses_a_refund_below_the_pool() fail {
  convict_suspended(convict_pool - 1)
}
