//// The registry checkpoint validator.
////
//// A checkpoint is the output at this validator's address that holds one
//// token of the registry's state policy named for the checkpoint's key: the
//// active token of the AID (Lean `ConsumerIdentity.representativeAsset`). The
//// registry's state policy and name are applied parameters. The validator
//// mints nothing: the registry's fold delivers the checkpoint with its token,
//// and every spend keeps that token, once, at this address.

use aiken/builtin
use aiken/collection/list
use aiken/crypto.{blake2b_256}
use aiken/primitive/bytearray
use cardano/address.{Credential, Script, from_script, from_verification_key}
use cardano/assets.{
  PolicyId, from_asset, from_lovelace, lovelace_of, merge, quantity_of,
}
use cardano/transaction.{
  InlineDatum, Input, Output, OutputReference, Redeemer, ScriptPurpose,
  Transaction, Withdraw, find_input,
}
use cardano_keri/application/repayment.{repays}
use cardano_keri/checkpoint/claim.{claim_name}
use cardano_keri/checkpoint/datum.{
  CheckpointConvicted, CheckpointLive, ClaimRecorded, NoRecord, RecordedRotation,
  RotationRecorded, convicted_aid,
}
use cardano_keri/checkpoint/deposit.{deposit_authorized, required_intent}
use cardano_keri/checkpoint/enforcement_observer.{authorized_payee}
use cardano_keri/checkpoint/freeze_bond.{freeze_bond_valid}
use cardano_keri/checkpoint/observer.{
  ObserverEnvelope, observe_advance, observe_convict, observe_freeze,
}
use cardano_keri/checkpoint/qualified
use cardano_keri/checkpoint/refund
use cardano_keri/checkpoint/registration.{valid_registration_deposit}
use cardano_keri/checkpoint/role.{Active}
use cardano_keri/checkpoint/suspension.{
  bond_of, opening_time, pays, stake_of, window_passed, write_form,
}
use cardano_keri/checkpoint/value.{held_value, with_value}
use singular_state/preimage.{
  RegistryIdentity, active_token_name, approval_name, termination_preimage,
}

///
/// A checkpoint has nothing recorded, or is claimed or suspended (Lean `Suspension.SState`). A
/// bonded claim that a rotation lacks its outgoing quorum suspends it unless a
/// refutation spends the claim before settlement does.
/// The bond option of an Advance (Lean `BondOp`): keep the bond state, or
/// deposit the bond. Constructor indices are wire surface.
pub type BondOp {
  /// The successor keeps the frozen flag of the spent checkpoint.
  Keep
  /// The successor is unfrozen and holds the bond again. The signatures are
  /// pairs of a position in the successor's current keys and the signature
  /// bytes over the deposit intent (see `cardano_keri/checkpoint/deposit`).
  Deposit { signatures: List<(Int, ByteArray)> }
}

pub type SpendRedeemer {
  /// `payee_output_index` names the output that receives the premium when
  /// the pool covers it; it is not read otherwise. `bond` is the Lean's
  /// `.rotate sn' op payee` option.
  Advance { payee_output_index: Int, bond: BondOp, successor_index: Int }
  Convict { convictor_pkh: ByteArray, convictor_output_index: Int }
  /// Index two was the retired migration spend. Constructor indices are wire
  /// surface and this generation's builders are the deployed generation's, so
  /// the number stays taken and its arm refuses every transaction.
  Retired
  /// Freeze a live checkpoint whose pool is below the premium, on the
  /// controller's own later witnessed rotation (#345). Appended after
  /// the retired index: nothing renumbers. `hunter_output_index` names the output
  /// that receives the freeze bond.
  Freeze { hunter_output_index: Int, successor_index: Int }
  /// Add `amount`, at least one premium, to the pool of a live checkpoint
  /// whose top-up mark is clear (#522). Appended after `Freeze`: nothing
  /// renumbers. Anyone may do it; the mark stays set until the next rotation.
  TopUp { amount: Int }
  /// Release the convicted output of a convicted checkpoint into the booking of its
  /// termination (Lean `convictedOutputReleased`). Appended after `TopUp`.
  Release
  /// Open a claim on an unfrozen checkpoint with nothing recorded (Lean `suspend`): the
  /// claimed datum is at `successor_index`. Appended after `Release`, as are
  /// the next two.
  Suspend { successor_index: Int }
  /// Settle a claim whose window has passed (Lean `settle`):
  /// `suspender_output_index` names the output that receives the freeze bond and
  /// the stake.
  Settle { suspender_output_index: Int, successor_index: Int }
  /// Refute a claim with a confirmed rotation strictly earlier than the claimed
  /// one (Lean `refuteEarlier`).
  RefuteEarlier { payee_output_index: Int, successor_index: Int }
}

pub const checkpoint_min_ada: Int = 5_000_000

validator checkpoint_register(
  /// The state policy of the registry whose checkpoints these are (the hash of
  /// the Singular state script of the release) and the registry's name: together the registry identity the active token of an
  /// AID is named in.
  state_policy: PolicyId,
  registry_name: ByteArray,
  advance_hash: PolicyId,
  enforcement_hash: PolicyId,
  /// Applied credential of `observer_entitlement`. Required beside
  /// `observer_enforcement` on every Convict settlement; both withdrawal
  /// redeemers must be the same envelope value.
  entitlement_hash: PolicyId,
  /// The network a refund address must be written for.
  network_id: Int,
  d_reg: Int,
  freeze_bond: Int,
  /// The premium (Lean `Params.P`) a rotation pays from the pool.
  premium: Int,
  /// The application policy the termination approvals are minted under.
  application_policy: PolicyId,
  /// How long after its opening a claim can first be settled, in milliseconds
  /// (Lean `SParams.window`).
  window: Int,
  /// The stake a claim locks (Lean `SParams.stake`).
  stake: Int,
  /// What a refuted stake donates to the treasury (Lean
  /// `SParams.treasuryAmount`); the refuter gets the rest.
  treasury_amount: Int,
  /// The claim policy, which attests a claim's signed rotation.
  claim_hash: PolicyId,
) {
  spend(
    _datum: Option<Data>,
    redeemer: Data,
    own_ref: OutputReference,
    tx: Transaction,
  ) {
    expect valid_registration_deposit(d_reg)
    expect freeze_bond_valid(freeze_bond)
    expect premium >= 0
    expect window > 0 && 0 < treasury_amount && treasury_amount <= stake
    expect spend_redeemer: SpendRedeemer = redeemer
    let registry = RegistryIdentity {
      policy: state_policy,
      name: registry_name,
    }
    when spend_redeemer is {
      Advance { payee_output_index, bond, successor_index } -> {
        expect
          ran_rotation_check(
            advance_hash,
            own_hash(tx, own_ref),
            observe_advance,
            own_ref,
            successor_index,
            tx,
          )
        validate_advance(
          registry,
          network_id,
          d_reg,
          freeze_bond,
          premium,
          treasury_amount,
          False,
          payee_output_index,
          bond,
          successor_index,
          own_ref,
          tx,
        )
      }
      Convict { convictor_pkh, convictor_output_index } -> {
        expect
          ran_convict_check(
            enforcement_hash,
            entitlement_hash,
            own_hash(tx, own_ref),
            convictor_pkh,
            own_ref,
            tx,
          )
        validate_convict(
          registry,
          network_id,
          d_reg,
          freeze_bond,
          convictor_pkh,
          convictor_output_index,
          own_ref,
          tx,
        )
      }
      Retired -> False
      Freeze { hunter_output_index, successor_index } -> {
        expect
          ran_rotation_check(
            advance_hash,
            own_hash(tx, own_ref),
            observe_freeze,
            own_ref,
            successor_index,
            tx,
          )
        validate_freeze(
          registry,
          d_reg,
          freeze_bond,
          premium,
          hunter_output_index,
          successor_index,
          own_ref,
          tx,
        )
      }
      TopUp { amount } ->
        validate_top_up(
          registry,
          d_reg,
          freeze_bond,
          premium,
          amount,
          own_ref,
          tx,
        )
      Release -> validate_release(registry, application_policy, own_ref, tx)
      Suspend { successor_index } ->
        validate_suspend(
          registry,
          network_id,
          window,
          stake,
          claim_hash,
          successor_index,
          own_ref,
          tx,
        )
      Settle { suspender_output_index, successor_index } ->
        validate_settle(
          registry,
          network_id,
          freeze_bond,
          window,
          suspender_output_index,
          successor_index,
          own_ref,
          tx,
        )
      RefuteEarlier { payee_output_index, successor_index } -> {
        expect
          ran_rotation_check(
            advance_hash,
            own_hash(tx, own_ref),
            observe_advance,
            own_ref,
            successor_index,
            tx,
          )
        validate_advance(
          registry,
          network_id,
          d_reg,
          freeze_bond,
          premium,
          treasury_amount,
          True,
          payee_output_index,
          Keep,
          successor_index,
          own_ref,
          tx,
        )
      }
    }
  }

  else(_) {
    fail
  }
}

fn own_hash(tx: Transaction, own_ref: OutputReference) -> PolicyId {
  expect Some(own_input) = find_input(tx.inputs, own_ref)
  expect Script(hash) = own_input.output.address.payment_credential
  hash
}

/// The attestation of this action over this spent output is minted in this transaction.
fn ran_rotation_check(
  advance_hash: PolicyId,
  checkpoint_policy: PolicyId,
  action: Int,
  own_ref: OutputReference,
  successor_index: Int,
  tx: Transaction,
) -> Bool {
  let claim: Data = Claimed {
    tag: "cardano-keri/advance/v1",
    action,
    checkpoint_policy,
    spent: own_ref,
    successor_index,
  }
  quantity_of(tx.mint, advance_hash, blake2b_256(builtin.serialise_data(claim))) == 1
}

type Claimed {
  tag: ByteArray,
  action: Int,
  checkpoint_policy: PolicyId,
  spent: OutputReference,
  successor_index: Int,
}

fn ran_convict_check(
  enforcement_hash: PolicyId,
  entitlement_hash: PolicyId,
  checkpoint_policy: PolicyId,
  payee_pkh: ByteArray,
  own_ref: OutputReference,
  tx: Transaction,
) -> Bool {
  ran_observed_enforcement(
    enforcement_hash,
    entitlement_hash,
    checkpoint_policy,
    observe_convict,
    payee_pkh,
    own_ref,
    tx,
  )
}

fn zero_withdrawal(tx: Transaction, credential: Credential) -> Bool {
  list.any(
    tx.withdrawals,
    fn(Pair(withdrawal_credential, lovelace)) {
      withdrawal_credential == credential && lovelace == 0
    },
  )
}

fn required_envelope(
  tx: Transaction,
  credential: Credential,
) -> ObserverEnvelope {
  expect Some(Pair(_, redeemer)) = list.find(
    tx.redeemers,
    fn(Pair(purpose, _): Pair<ScriptPurpose, Redeemer>) -> Bool {
      when purpose is {
        Withdraw(redeemer_credential) -> redeemer_credential == credential
        _ -> False
      }
    },
  )
  expect envelope: ObserverEnvelope = redeemer
  envelope
}

/// Both applied observer credentials must appear as zero-lovelace
/// withdrawals, and their redeemers must be the same `ObserverEnvelope`
/// value — not two independently asserted payees.
fn ran_observed_enforcement(
  enforcement_hash: PolicyId,
  entitlement_hash: PolicyId,
  checkpoint_policy: PolicyId,
  action: Int,
  payee_pkh: ByteArray,
  own_ref: OutputReference,
  tx: Transaction,
) -> Bool {
  let enforcement_credential: Credential = Script(enforcement_hash)
  let entitlement_credential: Credential = Script(entitlement_hash)
  expect zero_withdrawal(tx, enforcement_credential)
  expect zero_withdrawal(tx, entitlement_credential)
  let enforcement_envelope = required_envelope(tx, enforcement_credential)
  let entitlement_envelope = required_envelope(tx, entitlement_credential)
  expect enforcement_envelope == entitlement_envelope
  let claim = enforcement_envelope.claim
  claim.action == action && claim.checkpoint_policy == checkpoint_policy && claim.own_ref == Some(
    own_ref,
  ) && authorized_payee(enforcement_envelope) == Some(payee_pkh)
}

/// The output at `output_index` pays exactly `lovelace` to the key
/// `recipient_pkh` and names `own_ref`, the checkpoint it repays (Lean
/// `FlowPaid`): the convictor's share counts only when made for this conviction.
fn expect_exact_payout(
  outputs: List<Output>,
  output_index: Int,
  recipient_pkh: ByteArray,
  lovelace: Int,
  own_ref: OutputReference,
) -> Bool {
  expect bytearray.length(recipient_pkh) == 28
  expect Some(output) = list.at(outputs, output_index)
  expect output.address == from_verification_key(recipient_pkh)
  expect output.value == from_lovelace(lovelace)
  expect repays(output, own_ref)
  True
}

/// Advance a live checkpoint (Lean `Step.advance`, and the refutation of a claim
/// by an earlier rotation): the successor keeps the registration facts and takes
/// the rotated keys. The premium, and the share of a refuted stake, go to the
/// payee output, which names the spent checkpoint by the repayment datum: a
/// payment made for another input, or for none, does not pay it.
fn validate_advance(
  registry: RegistryIdentity,
  network_id: Int,
  d_reg: Int,
  freeze_bond: Int,
  premium: Int,
  treasury_amount: Int,
  earlier: Bool,
  payee_output_index: Int,
  bond: BondOp,
  successor_index: Int,
  own_ref: OutputReference,
  tx: Transaction,
) -> Bool {
  let Transaction { inputs, outputs, mint, .. } = tx
  expect Some(own_input) = find_input(inputs, own_ref)
  expect Script(own_hash) = own_input.output.address.payment_credential
  expect own_input.output.address == role.address(own_hash, Active)
  expect InlineDatum(old_data) = own_input.output.datum
  let (old, recorded) = datum.read_recorded(old_data)
  expect CheckpointLive { aid, frozen, born_at, refund_to, .. } = old
  let aid_name = active_token_name(registry, aid)
  expect quantity_of(own_input.output.value, registry.policy, aid_name) == 1
  expect Some(state_output) = list.at(outputs, successor_index)
  expect state_output.address == from_script(own_hash)
  expect InlineDatum(new_data) = state_output.datum
  let new = datum.read(new_data)
  expect  
      CheckpointLive {
        sn: new_sn,
        epoch: new_epoch,
        poisoned: False,
        frozen: new_frozen,
        born_at: new_born_at,
        refund_to: new_refund_to,
        topped_up: False,
        keys: new_keys,
        ..
      }
    = new
  expect and {
      new_born_at == born_at,
      new_refund_to == refund_to,
    }
  // A claim is refuted by its own rotation, or by one strictly earlier; a
  // suspension is lifted by the rotation it was settled on, keeping the bond
  // option. Which event sits at that number is the change policy's to check.
  expect
    when recorded is {
      NoRecord -> !earlier
      ClaimRecorded(claim) ->
        if earlier {
          new_sn < claim.sn
        } else {
          new_sn == claim.sn
        }
      RotationRecorded(rotation) ->
        !earlier && new_sn == rotation.sn && bond == Keep
    }
  // The bond option (Lean `Env.bondOpOk`). Keep leaves the frozen flag as it
  // was. Deposit unfreezes, and the keys the rotation reveals (the successor's
  // current keys, proved by the rotation observer) signed the intent for this
  // spent output and this amount, `B - bHeld`: the bond when the spent state is
  // frozen, nothing when it is not.
  expect Some(new_cur_raw) = qualified.key_payloads(new_keys.cur_keys)
  expect
    when bond is {
      Keep -> new_frozen == frozen
      Deposit { signatures } ->
        !new_frozen && deposit_authorized(
          new_cur_raw,
          new_keys.cur_threshold,
          signatures,
          required_intent(
            network_id,
            own_hash,
            own_ref,
            aid,
            new_sn,
            new_epoch,
            if frozen {
              freeze_bond
            } else {
              0
            },
          ),
        )
    }
  expect quantity_of(mint, registry.policy, aid_name) == 0
  expect Some(pool) = with_value(
    checkpoint_min_ada,
    d_reg,
    bond_of(recorded, freeze_bond),
    old,
    lovelace_of(own_input.output.value) - stake_of(recorded),
  )
  let paid = premium <= pool
  let pool_after = if paid {
    pool - premium
  } else {
    pool
  }
  expect
    state_output.value == (
      from_lovelace(
        held_value(checkpoint_min_ada, d_reg, freeze_bond, new, pool_after),
      )
        |> merge(from_asset(registry.policy, aid_name, 1))
    )
  // A refuted stake is split: the treasury amount is donated and the rest goes
  // to the refuter with the premium. The three redeemers are this spend and
  // the two attestations, so no other spend counts the same payment.
  expect
    when recorded is {
      ClaimRecorded(_) ->
        tx.treasury_donation == Some(treasury_amount) && list.length(
          tx.redeemers,
        ) == 3
      _ -> True
    }
  let share = when recorded is {
    ClaimRecorded(claim) -> claim.stake - treasury_amount
    _ -> 0
  }
  let due = if paid {
    premium + share
  } else {
    share
  }
  if paid || share > 0 {
    expect Some(payee) = list.at(outputs, payee_output_index)
    quantity_of(payee.value, registry.policy, aid_name) == 0 && lovelace_of(
      payee.value,
    ) >= due && repays(payee, own_ref)
  } else {
    True
  }
}

/// Freeze a live checkpoint (Lean `Step.freeze`): the pool is below the premium,
/// the checkpoint is neither frozen nor poisoned, and the successor is the same
/// datum with `frozen` set, holding the minimum ADA, the deposit and the pool.
/// The freeze bond leaves to the hunter output, which names the spent checkpoint
/// by the repayment datum. The rotation evidence is the
/// observer's, bound to this output by `ran_rotation_check`.
fn validate_freeze(
  registry: RegistryIdentity,
  d_reg: Int,
  freeze_bond: Int,
  premium: Int,
  hunter_output_index: Int,
  successor_index: Int,
  own_ref: OutputReference,
  tx: Transaction,
) -> Bool {
  let Transaction { inputs, outputs, mint, .. } = tx
  expect Some(own_input) = find_input(inputs, own_ref)
  expect Script(own_hash) = own_input.output.address.payment_credential
  expect own_input.output.address == role.address(own_hash, Active)
  expect InlineDatum(old_data) = own_input.output.datum
  let old = datum.read(old_data)
  expect  
      CheckpointLive {
        aid,
        sn,
        epoch,
        poisoned: False,
        frozen: False,
        born_at,
        refund_to,
        topped_up,
        keys,
      }
    = old
  let aid_name = active_token_name(registry, aid)
  expect quantity_of(own_input.output.value, registry.policy, aid_name) == 1
  expect Some(pool) = with_value(
    checkpoint_min_ada,
    d_reg,
    freeze_bond,
    old,
    lovelace_of(own_input.output.value),
  )
  expect pool < premium
  expect quantity_of(mint, registry.policy, aid_name) == 0
  let frozen = CheckpointLive {
    aid,
    sn,
    epoch,
    poisoned: False,
    frozen: True,
    born_at,
    refund_to,
    topped_up,
    keys,
  }
  expect Some(state_output) = list.at(outputs, successor_index)
  expect state_output.address == from_script(own_hash)
  expect state_output.datum == InlineDatum(datum.write(frozen))
  expect
    state_output.value == (
      from_lovelace(
        held_value(checkpoint_min_ada, d_reg, freeze_bond, frozen, pool),
      )
        |> merge(from_asset(registry.policy, aid_name, 1))
    )
  expect Some(hunter) = list.at(outputs, hunter_output_index)
  quantity_of(hunter.value, registry.policy, aid_name) == 0 && lovelace_of(
    hunter.value,
  ) >= freeze_bond && repays(hunter, own_ref)
}

/// Convict a live checkpoint: the token stays at the checkpoint address in a
/// convicted checkpoint output that holds the minimum ADA, the convictor receives the
/// registration deposit, and the refund address receives the bond (unless
/// frozen) and the pool. Each payment is made by outputs whose inline datum is
/// the repayment datum naming the spent checkpoint (Lean `FlowPaid`); so is the
/// stake of a claim, returned to its claimant (Lean `SFlowPaid`). An address
/// owed both, a claimant who is the refund address, is paid both by the outputs
/// naming the checkpoint together.
fn validate_convict(
  registry: RegistryIdentity,
  network_id: Int,
  d_reg: Int,
  freeze_bond: Int,
  convictor_pkh: ByteArray,
  convictor_output_index: Int,
  own_ref: OutputReference,
  tx: Transaction,
) -> Bool {
  let Transaction { inputs, outputs, mint, .. } = tx
  expect Some(own_input) = find_input(inputs, own_ref)
  expect Script(own_hash) = own_input.output.address.payment_credential
  expect own_input.output.address == role.address(own_hash, Active)
  expect InlineDatum(source_data) = own_input.output.datum
  let (live, recorded) = datum.read_recorded(source_data)
  expect CheckpointLive { aid, sn, epoch, frozen, refund_to, .. } = live
  let aid_name = active_token_name(registry, aid)
  expect quantity_of(own_input.output.value, registry.policy, aid_name) == 1
  expect Some(pool) = with_value(
    checkpoint_min_ada,
    d_reg,
    bond_of(recorded, freeze_bond),
    live,
    lovelace_of(own_input.output.value) - stake_of(recorded),
  )
  expect quantity_of(mint, registry.policy, aid_name) == 0
  let terminated = CheckpointConvicted { aid, sn, epoch }
  expect [convicted_output] = list.filter(
    outputs,
    fn(output) { quantity_of(output.value, registry.policy, aid_name) > 0 },
  )
  let convicted_datum: Data = datum.write(terminated)
  expect and {
      convicted_output.address == from_script(own_hash),
      convicted_output.datum == InlineDatum(convicted_datum),
      convicted_output.value == (
        from_lovelace(
          held_value(checkpoint_min_ada, d_reg, freeze_bond, terminated, 0),
        )
          |> merge(from_asset(registry.policy, aid_name, 1))
      ),
    }
  let bond_held = if frozen {
    0
  } else {
    bond_of(recorded, freeze_bond)
  }
  // A claim ends with its whole stake back to the claimant, in outputs that
  // name this spend. The five redeemers are this spend, the two observers, the
  // commitment spend and the marker burn.
  expect
    when recorded is {
      ClaimRecorded(_) -> list.length(tx.redeemers) == 5
      _ -> True
    }
  let refund_owed = bond_held + pool
  let stake_owed = stake_of(recorded)
  let claimant = when recorded is {
    ClaimRecorded(claim) -> claim.suspender
    _ -> refund_to
  }
  let refund_due = if stake_owed > 0 && claimant == refund_to {
    refund_owed + stake_owed
  } else {
    refund_owed
  }
  expect
    expect_exact_payout(
      outputs,
      convictor_output_index,
      convictor_pkh,
      d_reg,
      own_ref,
    )
  expect
    paid_naming(
      network_id,
      outputs,
      convictor_output_index,
      refund_to,
      refund_due,
      own_ref,
    )
  stake_owed == 0 || claimant == refund_to || paid_naming(
    network_id,
    outputs,
    convictor_output_index,
    claimant,
    stake_owed,
    own_ref,
  )
}

/// The outputs other than the convictor's that name `own_ref` pay at least
/// `required` lovelace together to the address whose ledger bytes are given
/// (Lean `SFlowPaid`, `paidToAddressNaming`). An output that names another
/// input, or none, is not counted. A payment of nothing needs no output.
fn paid_naming(
  network_id: Int,
  outputs: List<Output>,
  skip_index: Int,
  address: ByteArray,
  required: Int,
  own_ref: OutputReference,
) -> Bool {
  required == 0 || required <= list.indexed_foldr(
    outputs,
    0,
    fn(index, output, paid) {
      if index != skip_index && refund.ledger_bytes(network_id, output.address) == Some(
        address,
      ) && repays(output, own_ref) {
        paid + lovelace_of(output.value)
      } else {
        paid
      }
    },
  )
}

/// Open a claim (Lean `Step.suspend`): an unfrozen checkpoint with nothing recorded keeps
/// its facts and gains the claim, its output gains exactly the stake. The claim
/// policy attests the signed rotation the claim records; the opening time is
/// the exclusive upper bound of the validity range.
fn validate_suspend(
  registry: RegistryIdentity,
  network_id: Int,
  window: Int,
  stake: Int,
  claim_hash: PolicyId,
  successor_index: Int,
  own_ref: OutputReference,
  tx: Transaction,
) -> Bool {
  let Transaction { inputs, outputs, mint, validity_range, .. } = tx
  expect Some(own_input) = find_input(inputs, own_ref)
  expect Script(own_hash) = own_input.output.address.payment_credential
  expect own_input.output.address == role.address(own_hash, Active)
  expect InlineDatum(old_data) = own_input.output.datum
  let old = datum.read(old_data)
  expect CheckpointLive { aid, frozen: False, .. } = old
  let aid_name = active_token_name(registry, aid)
  expect quantity_of(own_input.output.value, registry.policy, aid_name) == 1
  expect quantity_of(mint, registry.policy, aid_name) == 0
  expect Some(state_output) = list.at(outputs, successor_index)
  expect state_output.address == from_script(own_hash)
  expect InlineDatum(new_data) = state_output.datum
  let (_, recorded) = datum.read_recorded(new_data)
  expect ClaimRecorded(claim) = recorded
  expect Some(opened_at) = opening_time(validity_range, window)
  expect and {
      new_data == write_form(old, recorded),
      claim.stake == stake,
      claim.opened_at == opened_at,
      refund.payable(network_id, claim.suspender),
      quantity_of(
        mint,
        claim_hash,
        claim_name(own_hash, own_ref, successor_index),
      ) == 1,
    }
  state_output.value == (
    from_lovelace(lovelace_of(own_input.output.value) + stake)
      |> merge(from_asset(registry.policy, aid_name, 1))
  )
}

/// Settle a claim (Lean `Step.settle`): once its window has passed, the freeze
/// bond and the stake go to the claimant, in an output naming the spent
/// checkpoint by the repayment datum (Lean `SFlowPaid`), and the checkpoint is
/// suspended on the claimed rotation. The one redeemer is this spend.
fn validate_settle(
  registry: RegistryIdentity,
  network_id: Int,
  freeze_bond: Int,
  window: Int,
  suspender_output_index: Int,
  successor_index: Int,
  own_ref: OutputReference,
  tx: Transaction,
) -> Bool {
  let Transaction { inputs, outputs, mint, validity_range, .. } = tx
  expect Some(own_input) = find_input(inputs, own_ref)
  expect Script(own_hash) = own_input.output.address.payment_credential
  expect own_input.output.address == role.address(own_hash, Active)
  expect InlineDatum(old_data) = own_input.output.datum
  let (old, recorded) = datum.read_recorded(old_data)
  expect ClaimRecorded(claim) = recorded
  expect CheckpointLive { aid, .. } = old
  let aid_name = active_token_name(registry, aid)
  expect quantity_of(own_input.output.value, registry.policy, aid_name) == 1
  expect quantity_of(mint, registry.policy, aid_name) == 0
  expect window_passed(validity_range, claim.opened_at, window)
  expect list.length(tx.redeemers) == 1
  expect Some(state_output) = list.at(outputs, successor_index)
  expect state_output.address == from_script(own_hash)
  let settled = write_form(
    old,
    RotationRecorded(RecordedRotation { sn: claim.sn, digest: claim.digest }),
  )
  expect state_output.datum == InlineDatum(settled)
  expect
    state_output.value == (
      from_lovelace(
        lovelace_of(own_input.output.value) - freeze_bond - claim.stake,
      )
        |> merge(from_asset(registry.policy, aid_name, 1))
    )
  expect Some(claimant) = list.at(outputs, suspender_output_index)
  quantity_of(claimant.value, registry.policy, aid_name) == 0 && pays(
    network_id,
    claimant,
    claim.suspender,
    freeze_bond + claim.stake,
  ) && repays(claimant, own_ref)
}

/// Top up a live checkpoint (Lean `Step.topUp`): anyone adds at least one
/// premium to the pool, once per key state. The successor is the spent datum
/// with the top-up mark set and holds exactly the amount more; nothing is
/// signed, no observer runs and no validity range is read. The token stays
/// and nothing is minted or burnt under the policy.
fn validate_top_up(
  registry: RegistryIdentity,
  d_reg: Int,
  freeze_bond: Int,
  premium: Int,
  amount: Int,
  own_ref: OutputReference,
  tx: Transaction,
) -> Bool {
  let Transaction { inputs, outputs, mint, .. } = tx
  expect Some(own_input) = find_input(inputs, own_ref)
  expect Script(own_hash) = own_input.output.address.payment_credential
  expect own_input.output.address == role.address(own_hash, Active)
  expect InlineDatum(old_data) = own_input.output.datum
  let (old, recorded) = datum.read_recorded(old_data)
  expect  
      CheckpointLive {
        aid,
        sn,
        epoch,
        poisoned,
        frozen,
        born_at,
        refund_to,
        topped_up: False,
        keys,
      }
    = old
  expect premium <= amount
  let aid_name = active_token_name(registry, aid)
  expect quantity_of(own_input.output.value, registry.policy, aid_name) == 1
  expect Some(pool) = with_value(
    checkpoint_min_ada,
    d_reg,
    bond_of(recorded, freeze_bond),
    old,
    lovelace_of(own_input.output.value) - stake_of(recorded),
  )
  expect quantity_of(mint, registry.policy, aid_name) == 0
  expect
    list.length(
      list.filter(
        inputs,
        fn(input) {
          input.output.address.payment_credential == Script(own_hash)
        },
      ),
    ) == 1
  let marked = CheckpointLive {
    aid,
    sn,
    epoch,
    poisoned,
    frozen,
    born_at,
    refund_to,
    topped_up: True,
    keys,
  }
  expect [state_output] = list.filter(
    outputs,
    fn(output) { output.address == from_script(own_hash) },
  )
  expect state_output.datum == InlineDatum(write_form(marked, recorded))
  let held = held_value(
    checkpoint_min_ada,
    d_reg,
    bond_of(recorded, freeze_bond),
    marked,
    pool + amount,
  ) + stake_of(recorded)
  state_output.value == (
    from_lovelace(held) |> merge(from_asset(registry.policy, aid_name, 1))
  )
}

/// Release the convicted output of a convicted checkpoint (Lean
/// `convictedOutputReleased`): the transaction mints exactly one termination approval
/// of this registry and of the key of the convicted datum's AID, under the
/// application policy. Nothing else is read: the application checks the rest
/// of the booking.
fn validate_release(
  registry: RegistryIdentity,
  application_policy: PolicyId,
  own_ref: OutputReference,
  tx: Transaction,
) -> Bool {
  expect Some(own_input) = find_input(tx.inputs, own_ref)
  expect InlineDatum(raw) = own_input.output.datum
  when convicted_aid(raw) is {
    Some(aid) ->
      quantity_of(
        tx.mint,
        application_policy,
        approval_name(termination_preimage(aid, registry)),
      ) == 1
    None -> False
  }
}
