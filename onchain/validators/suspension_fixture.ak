//// The transactions the claimed and suspended checkpoint tests run: one Lean unit is `unit` lovelace, one Lean slot is
//// `slot` milliseconds, and the registry's amounts are those of the Lean rows (`D = 100`, `B = 5`, `P = 2`, a stake of
//// 11 of which 7 are donated when the claim is refuted, a window of 3 slots).
////
//// The key state is a fixed one: these transactions exercise the checkpoint validator, which reads no signed event.
//// What the change policy and the claim policy attest stands in the mint field, or does not.

use aiken/builtin
use aiken/collection/list
use aiken/crypto.{blake2b_256}
use aiken/interval.{Finite, Interval, IntervalBound, PositiveInfinity}
use aiken/primitive/bytearray
use cage_context.{input_at}
use cardano/address.{from_script, from_verification_key}
use cardano/assets.{PolicyId, Value, from_asset, from_lovelace, merge, zero}
use cardano/transaction.{
  InlineDatum, NoDatum, Output, OutputReference, ScriptPurpose, Spend,
  Transaction,
}
use cardano_keri/application/repayment.{repayment_datum}
use cardano_keri/checkpoint/claim.{claim_name}
use cardano_keri/checkpoint/datum.{
  CheckpointClaimed, CheckpointConvicted, CheckpointDatumV2, CheckpointLive,
  CheckpointSuspended, RecordedRotation, SuspensionClaim,
}
use cardano_keri/testing/registry_fixture.{representative}
use deposit_fixture
use freeze_fixture

// ---------------------------------------------------------------------
// The deployment
// ---------------------------------------------------------------------

pub const network_id: Int = 1

pub const policy: PolicyId =
  #"cccccccccccccccccccccccccccccccccccccccccccccccccccccccc"

pub const change_policy: PolicyId =
  #"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

pub const fact_policy: PolicyId =
  #"ababababababababababababababababababababababababababababab"

pub const claim_policy: PolicyId =
  #"d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3"

pub const unit: Int = 1_000_000

pub const slot: Int = 1_000

pub const start: Int = 1_800_000_000_000

pub const mc: Int = 5_000_000

pub const d_reg: Int = 100_000_000

pub const freeze_bond: Int = 5_000_000

pub const premium: Int = 2_000_000

pub const stake: Int = 11_000_000

pub const treasury_amount: Int = 7_000_000

pub const window: Int = 3_000

pub fn time(at: Int) -> Int {
  start + at * slot
}

/// The key hash that stands for a Lean address.
pub fn key_of(address: Int) -> ByteArray {
  bytearray.from_int_big_endian(address, 28)
}

/// The ledger bytes of the enterprise address of that key, as a datum records it.
pub fn address_of(address: Int) -> ByteArray {
  bytearray.concat(#"61", key_of(address))
}

/// The digest that stands for a Lean event digest.
pub fn digest_of(digest: Int) -> ByteArray {
  bytearray.from_int_big_endian(digest, 32)
}

pub fn spent_ref() -> OutputReference {
  freeze_fixture.spent_ref()
}

// ---------------------------------------------------------------------
// Datums
// ---------------------------------------------------------------------

/// A live datum with the Lean state's facts; the pool is in the output's value, not in the datum.
pub fn live(
  sn: Int,
  epoch: Int,
  poisoned: Bool,
  frozen: Bool,
  topped_up: Bool,
) -> CheckpointDatumV2 {
  CheckpointLive {
    aid: freeze_fixture.parts(freeze_fixture.live(False, False)).aid,
    sn,
    epoch,
    poisoned,
    frozen,
    born_at: start,
    refund_to: address_of(6),
    topped_up,
    keys: freeze_fixture.spent_keys(),
  }
}

/// The datum of a convicted checkpoint awaiting the release of its termination.
pub fn terminated(sn: Int, epoch: Int) -> CheckpointDatumV2 {
  CheckpointConvicted {
    aid: freeze_fixture.parts(freeze_fixture.live(False, False)).aid,
    sn,
    epoch,
  }
}

/// The claim of a Lean state: who claims, the claimed rotation and when the claim was opened.
pub fn claim(
  suspender: Int,
  sn: Int,
  digest: Int,
  opened_at: Int,
) -> SuspensionClaim {
  SuspensionClaim {
    suspender: address_of(suspender),
    sn,
    digest: digest_of(digest),
    opened_at: time(opened_at),
    stake,
  }
}

pub fn no_record(state: CheckpointDatumV2) -> Data {
  datum.write(state)
}

pub fn claimed(state: CheckpointDatumV2, bet: SuspensionClaim) -> Data {
  datum.write_suspension(CheckpointClaimed { live: state, claim: bet })
}

pub fn suspended(state: CheckpointDatumV2, sn: Int, digest: Int) -> Data {
  datum.write_suspension(
    CheckpointSuspended {
      live: state,
      rotation: RecordedRotation { sn, digest: digest_of(digest) },
    },
  )
}

// ---------------------------------------------------------------------
// Transactions
// ---------------------------------------------------------------------

pub fn holding(lovelace: Int) -> Value {
  let registered = freeze_fixture.spent
  from_lovelace(lovelace) |> merge(representative(registered.cesr_aid, 1))
}

pub fn checkpoint_output(data: Data, lovelace: Int) -> Output {
  Output {
    address: from_script(policy),
    value: holding(lovelace),
    datum: InlineDatum(data),
    reference_script: None,
  }
}

pub fn paid(recipient: Int, lovelace: Int) -> Output {
  paid_naming(recipient, lovelace, spent_ref())
}

/// A payment made for the input at `repays`: the output names it by the repayment datum (Lean `FlowPaid`,
/// `SFlowPaid`), so the check of no other input counts it.
pub fn paid_naming(
  recipient: Int,
  lovelace: Int,
  repays: OutputReference,
) -> Output {
  Output {
    ..paid_untagged(recipient, lovelace),
    datum: InlineDatum(repayment_datum(repays)),
  }
}

/// A payment that names no input.
pub fn paid_untagged(recipient: Int, lovelace: Int) -> Output {
  Output {
    address: from_verification_key(key_of(recipient)),
    value: from_lovelace(lovelace),
    datum: NoDatum,
    reference_script: None,
  }
}

/// The change policy's attestation of a rotation of the checkpoint spent here, its successor first.
pub fn rotation_attested() -> Value {
  let name: Data = Named {
    tag: "cardano-keri/advance/v1",
    action: 1,
    checkpoint_policy: policy,
    spent: spent_ref(),
    successor_index: 0,
  }
  from_asset(change_policy, blake2b_256(builtin.serialise_data(name)), 1)
}

type Named {
  tag: ByteArray,
  action: Int,
  checkpoint_policy: PolicyId,
  spent: OutputReference,
  successor_index: Int,
}

/// The change policy's attestation of a freeze of the checkpoint spent here.
pub fn freeze_attested() -> Value {
  let name: Data = Named {
    tag: "cardano-keri/advance/v1",
    action: 2,
    checkpoint_policy: policy,
    spent: spent_ref(),
    successor_index: 0,
  }
  from_asset(change_policy, blake2b_256(builtin.serialise_data(name)), 1)
}

/// The claim policy's attestation of a claim on the checkpoint spent here, its successor first.
pub fn claim_attested() -> Value {
  from_asset(claim_policy, claim_name(policy, spent_ref(), 0), 1)
}

/// `redeemers` scripts run: this spend first, then as many more.
pub fn running(redeemers: Int) -> List<Pair<ScriptPurpose, Data>> {
  let nothing: Data = 0
  let mints = [change_policy, fact_policy, claim_policy, policy, #"01", #"02"]
  [
    Pair(Spend(spent_ref()), nothing),
    ..list.map(
      list.take(mints, redeemers - 1),
      fn(minted) { Pair(transaction.Mint(minted), nothing) },
    )
  ]
}

/// The spend of the checkpoint holding `input`, its successor first among the outputs.
pub fn spending(
  old: Data,
  input: Int,
  successor: Output,
  others: List<Output>,
  mint: Value,
  redeemers: Int,
) -> Transaction {
  Transaction {
    ..transaction.placeholder,
    inputs: [input_at(spent_ref(), checkpoint_output(old, input))],
    outputs: [successor, ..others],
    mint,
    redeemers: running(redeemers),
  }
}

/// The validity range a claim is opened in: one slot, ending at `at`.
pub fn opening(tx: Transaction, at: Int) -> Transaction {
  Transaction {
    ..tx,
    validity_range: Interval {
      lower_bound: IntervalBound(Finite(time(at - 1)), True),
      upper_bound: IntervalBound(Finite(time(at)), False),
    },
  }
}

/// A validity range that begins at `at`.
pub fn from_slot(tx: Transaction, at: Int) -> Transaction {
  Transaction {
    ..tx,
    validity_range: Interval {
      lower_bound: IntervalBound(Finite(time(at)), True),
      upper_bound: IntervalBound(PositiveInfinity, False),
    },
  }
}

pub fn donating(tx: Transaction, lovelace: Int) -> Transaction {
  Transaction { ..tx, treasury_donation: Some(lovelace) }
}

// ---------------------------------------------------------------------
// Redeemers
// ---------------------------------------------------------------------

/// `Advance { payee_output_index, bond, successor_index }`, the successor first.
pub fn advance(payee_output_index: Int, deposit: Bool) -> Data {
  let index: Data = payee_output_index
  let bond = if deposit {
    let none: Data = []
    builtin.constr_data(1, [none])
  } else {
    builtin.constr_data(0, [])
  }
  builtin.constr_data(0, [index, bond, builtin.i_data(0)])
}

pub fn freeze() -> Data {
  builtin.constr_data(3, [builtin.i_data(1), builtin.i_data(0)])
}

pub fn top_up(amount: Int) -> Data {
  builtin.constr_data(4, [builtin.i_data(amount)])
}

pub fn suspend() -> Data {
  builtin.constr_data(6, [builtin.i_data(0)])
}

pub fn settle(suspender_output_index: Int) -> Data {
  builtin.constr_data(
    7,
    [builtin.i_data(suspender_output_index), builtin.i_data(0)],
  )
}

/// The retired action 8, kept to show it refused.
pub fn refute_earlier(payee_output_index: Int) -> Data {
  builtin.constr_data(
    8,
    [builtin.i_data(payee_output_index), builtin.i_data(0)],
  )
}

/// Nothing is minted.
pub fn nothing() -> Value {
  zero
}

// ---------------------------------------------------------------------
// A deposit signed by the new keys
// ---------------------------------------------------------------------

/// The checkpoint a signed deposit rotation spends: the signed vector's spent state, live and unfrozen.
pub fn signed_old() -> CheckpointDatumV2 {
  deposit_fixture.old_datum(False, False)
}

/// The successor of the signed rotation: its keys are the ones that signed the deposit intent.
pub fn signed_new() -> CheckpointDatumV2 {
  deposit_fixture.new_datum(False)
}

/// The sequence number the signed rotation reaches. A claim refuted by this rotation names it.
pub fn signed_sn() -> Int {
  expect CheckpointLive { sn, .. } = signed_new()
  sn
}

/// `Advance` with the signatures of the new keys over the intent of this spend: the unfrozen checkpoint, nothing moves.
pub fn signed_deposit() -> Data {
  deposit_fixture.advance_redeemer(
    1,
    deposit_fixture.bond_deposit(deposit_fixture.signed(@"unfrozen")),
  )
}

/// `Advance` for the same rotation with a deposit that carries no signature.
pub fn unsigned_deposit() -> Data {
  deposit_fixture.advance_redeemer(1, deposit_fixture.bond_deposit([]))
}
