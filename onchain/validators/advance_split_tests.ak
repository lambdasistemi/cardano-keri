//// R1 RED: the two-policy advance (fact policy, change policy) and the checkpoint spend, for rotation and freeze,
//// on the current datum layout. Each purpose is evaluated on its own over the same transaction, as the ledger does.
//// Positive cases (suffix `_accepts`) are RED against the stubs and the observer-based checkpoint; refusal cases
//// (`fail`) each have a positive twin and are only meaningful once the twin passes. The expected asset names are
//// generated independently (scripts/advance-split-vectors.mjs). Depositing rotation is a separate RED increment.

use advance_attestation
use aiken/builtin
use aiken/collection/list
use aiken/crypto.{blake2b_256}
use booking_attestation
use cardano/address.{Script, from_script, from_verification_key}
use cardano/assets.{PolicyId, add, from_asset, from_lovelace, merge, zero}
use cardano/transaction.{
  InlineDatum, Input, NoDatum, Output, OutputReference, Transaction, placeholder,
}
use cardano_keri/application/configuration_vectors as cfg
use cardano_keri/checkpoint/advance.{AdvanceEvidence}
use cardano_keri/checkpoint/advance_split_vectors as sv
use cardano_keri/checkpoint/advance_vectors as receipts
use cardano_keri/checkpoint/datum.{
  CheckpointClaimed, CheckpointLive, CheckpointSuspended, KeyMaterial,
  KeyStateView, RecordedRotation, SuspensionClaim,
}
use cardano_keri/checkpoint/message.{aid_digest, qb64_verkey}
use cardano_keri/checkpoint/registration.{RegistrationEvidence}
use cardano_keri/checkpoint/split.{SignedFact, signed_name}
use cardano_keri/checkpoint/threshold.{Threshold, Unweighted, Weight, Weighted}
use cardano_keri/testing/booking_attestation_fixture.{
  Inception, attestation_redeemer, booking_of,
}
use cardano_keri/testing/keri_application_connected.{hash_proof_policy}
use cardano_keri/testing/keri_application_requests as requests
use cardano_keri/testing/keri_application_requests.{
  application, joint_config_input,
}
use cardano_keri/testing/repayment_fixture.{repays}
use cardano_keri/testing/suspension_terms
use checkpoint_register
use event_attestation
use singular_state/preimage.{RegistryIdentity, active_token_name}

const event_policy: PolicyId =
  #"e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1"

const change_policy: PolicyId =
  #"c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2"

const d_reg: Int = 1_000_000_000

const freeze_bond: Int = 5_000_000

const premium: Int = 2_000_000

const min_ada: Int = 5_000_000

const pool: Int = 3_000_000

/// One checkpoint of a transaction.
type Case {
  input: Input,
  successor: Output,
  payee: Output,
  successor_index: Int,
  payee_index: Int,
  envelope: Data,
  fact: Data,
  fact_name: ByteArray,
  change_name: ByteArray,
  own_ref: OutputReference,
  action: Int,
  token_name: ByteArray,
}

type Scenario {
  old_datum: Data,
  new_datum: Data,
  frozen_datum: Data,
  evidence: Data,
  freeze_payload: Data,
  fact: Data,
  txid: ByteArray,
  index: Int,
  token_name: ByteArray,
  fact_name: ByteArray,
  rotation_at_0: ByteArray,
  rotation_at_1: ByteArray,
  freeze_at_0: ByteArray,
  freeze_at_1: ByteArray,
}

fn two_key() -> Scenario {
  Scenario {
    old_datum: sv.two_key_old_datum(),
    new_datum: sv.two_key_new_datum(),
    frozen_datum: sv.two_key_frozen_datum(),
    evidence: sv.two_key_evidence(),
    freeze_payload: sv.two_key_freeze_payload(),
    fact: sv.two_key_fact(),
    txid: sv.two_key_txid,
    index: sv.two_key_index,
    token_name: sv.two_key_token_name,
    fact_name: sv.two_key_fact_name,
    rotation_at_0: sv.two_key_change_rotation_at_0,
    rotation_at_1: sv.two_key_change_rotation_at_1,
    freeze_at_0: sv.two_key_change_freeze_at_0,
    freeze_at_1: sv.two_key_change_freeze_at_1,
  }
}

fn unwitnessed() -> Scenario {
  Scenario {
    old_datum: sv.unwitnessed_old_datum(),
    new_datum: sv.unwitnessed_new_datum(),
    frozen_datum: sv.unwitnessed_frozen_datum(),
    evidence: sv.unwitnessed_evidence(),
    freeze_payload: sv.unwitnessed_freeze_payload(),
    fact: sv.unwitnessed_fact(),
    txid: sv.unwitnessed_txid,
    index: sv.unwitnessed_index,
    token_name: sv.unwitnessed_token_name,
    fact_name: sv.unwitnessed_fact_name,
    rotation_at_0: sv.unwitnessed_change_rotation_at_0,
    rotation_at_1: sv.unwitnessed_change_rotation_at_1,
    freeze_at_0: sv.unwitnessed_change_freeze_at_0,
    freeze_at_1: sv.unwitnessed_change_freeze_at_1,
  }
}

fn live_value(lovelace: Int, token_name: ByteArray) -> assets.Value {
  from_lovelace(lovelace)
    |> merge(from_asset(sv.state_policy, token_name, 1))
}

fn envelope_of(action: Int, ref: OutputReference, payload: Data) -> Data {
  let r: Data = ref
  builtin.constr_data(
    0,
    [
      builtin.constr_data(
        0,
        [
          builtin.i_data(action),
          builtin.b_data(sv.checkpoint_policy),
          builtin.constr_data(0, [r]),
        ],
      ),
      payload,
    ],
  )
}

/// A rotation (`action` 1) or a freeze (`action` 2) of one checkpoint, successor at `at`, payee or hunter at `payee_at`.
fn case_of(s: Scenario, action: Int, at: Int, payee_at: Int) -> Case {
  let ref = OutputReference { transaction_id: s.txid, output_index: s.index }
  let floor = min_ada + d_reg + freeze_bond
  let rotation = action == 1
  Case {
    input: Input {
      output_reference: ref,
      output: Output {
        address: from_script(sv.checkpoint_policy),
        value: live_value(
          if rotation {
            floor + pool
          } else {
            floor + 1_000_000
          },
          s.token_name,
        ),
        datum: InlineDatum(s.old_datum),
        reference_script: None,
      },
    },
    successor: Output {
      address: from_script(sv.checkpoint_policy),
      value: live_value(
        if rotation {
          floor + pool - premium
        } else {
          min_ada + d_reg + 1_000_000
        },
        s.token_name,
      ),
      datum: InlineDatum(
        if rotation {
          s.new_datum
        } else {
          s.frozen_datum
        },
      ),
      reference_script: None,
    },
    payee: Output {
      address: from_verification_key(
        #"aa00aa00aa00aa00aa00aa00aa00aa00aa00aa00aa00aa00aa00aa00",
      ),
      value: from_lovelace(
        if rotation {
          premium
        } else {
          freeze_bond
        },
      ),
      datum: InlineDatum(repays(ref)),
      reference_script: None,
    },
    successor_index: at,
    payee_index: payee_at,
    envelope: envelope_of(
      action,
      ref,
      if rotation {
        s.evidence
      } else {
        s.freeze_payload
      },
    ),
    fact: s.fact,
    fact_name: s.fact_name,
    change_name: if rotation {
      if at == 0 {
        s.rotation_at_0
      } else {
        s.rotation_at_1
      }
    } else if at == 0 {
      s.freeze_at_0
    } else {
      s.freeze_at_1
    },
    own_ref: ref,
    action,
    token_name: s.token_name,
  }
}

/// The attestations leave in a change output of the submitter; successors first, then payees, then change.
fn tx_of(cases: List<Case>) -> Transaction {
  let mint = list.foldl(
    cases,
    zero,
    fn(c, value) {
      value
        |> add(event_policy, c.fact_name, 1)
        |> add(change_policy, c.change_name, 1)
    },
  )
  let attestations = list.foldl(
    cases,
    zero,
    fn(c, value) {
      value
        |> add(event_policy, c.fact_name, 1)
        |> add(change_policy, c.change_name, 1)
    },
  )
  let change = Output {
    address: from_verification_key(
      #"bb00bb00bb00bb00bb00bb00bb00bb00bb00bb00bb00bb00bb00bb00",
    ),
    value: from_lovelace(5_000_000) |> merge(attestations),
    datum: NoDatum,
    reference_script: None,
  }
  Transaction {
    ..placeholder,
    inputs: list.map(cases, fn(c) { c.input }),
    outputs: list.concat(
      list.concat(
        list.map(cases, fn(c) { c.successor }),
        list.map(cases, fn(c) { c.payee }),
      ),
      [change],
    ),
    mint,
  }
}

fn facts_redeemer(cases: List<Case>) -> Data {
  builtin.constr_data(0, [builtin.list_data(list.map(cases, fn(c) { c.fact }))])
}

fn claims_redeemer(cases: List<Case>) -> Data {
  builtin.constr_data(
    0,
    [
      builtin.list_data(
        list.map(
          cases,
          fn(c) {
            builtin.constr_data(
              0,
              [c.envelope, builtin.i_data(c.successor_index)],
            )
          },
        ),
      ),
    ],
  )
}

fn fact_policy(cases: List<Case>, tx: Transaction) -> Bool {
  event_attestation.event_attestation.mint(
    0,
    facts_redeemer(cases),
    event_policy,
    tx,
  )
}

fn change_policy_runs(cases: List<Case>, tx: Transaction) -> Bool {
  advance_attestation.advance_attestation.mint(
    0,
    event_policy,
    claims_redeemer(cases),
    change_policy,
    tx,
  )
}

fn spend_of(c: Case, tx: Transaction) -> Bool {
  let kind: Data = if c.action == 1 {
    builtin.constr_data(
      0,
      [
        builtin.i_data(c.payee_index),
        builtin.constr_data(0, []),
        builtin.i_data(c.successor_index),
      ],
    )
  } else {
    builtin.constr_data(
      3,
      [builtin.i_data(c.payee_index), builtin.i_data(c.successor_index)],
    )
  }
  expect action: checkpoint_register.SpendRedeemer = kind
  checkpoint_register.checkpoint_register.spend(
    sv.state_policy,
    sv.registry_name,
    change_policy,
    #"",
    #"",
    0,
    d_reg,
    freeze_bond,
    premium,
    #"",
    suspension_terms.window,
    suspension_terms.stake,
    suspension_terms.treasury_amount,
    suspension_terms.claim_policy,
    None,
    action,
    c.own_ref,
    tx,
  )
}

fn only(cs: List<Case>) -> Case {
  expect [c] = cs
  c
}

// ---------------------------------------------------------------------------------------------
// one rotation: each purpose of the same transaction
// ---------------------------------------------------------------------------------------------
fn one_rotation() -> List<Case> {
  [case_of(two_key(), 1, 0, 1)]
}

test rotation_fact_accepts() {
  let cs = one_rotation()
  fact_policy(cs, tx_of(cs))
}

test rotation_change_accepts() {
  let cs = one_rotation()
  change_policy_runs(cs, tx_of(cs))
}

test rotation_spend_accepts() {
  let cs = one_rotation()
  spend_of(only(cs), tx_of(cs))
}

// ---------------------------------------------------------------------------------------------
// one freeze
// ---------------------------------------------------------------------------------------------
fn one_freeze() -> List<Case> {
  [case_of(two_key(), 2, 0, 1)]
}

test freeze_fact_accepts() {
  let cs = one_freeze()
  fact_policy(cs, tx_of(cs))
}

test freeze_change_accepts() {
  let cs = one_freeze()
  change_policy_runs(cs, tx_of(cs))
}

test freeze_spend_accepts() {
  let cs = one_freeze()
  spend_of(only(cs), tx_of(cs))
}

// ---------------------------------------------------------------------------------------------
// two distinct checkpoints at one address, each with its own successor (second at index 1; payees after)
// ---------------------------------------------------------------------------------------------
fn two_rotations() -> List<Case> {
  [case_of(two_key(), 1, 0, 2), case_of(unwitnessed(), 1, 1, 3)]
}

test two_fact_accepts() {
  let cs = two_rotations()
  fact_policy(cs, tx_of(cs))
}

test two_change_accepts() {
  let cs = two_rotations()
  change_policy_runs(cs, tx_of(cs))
}

test two_spend_first_accepts() {
  let cs = two_rotations()
  expect [a, _] = cs
  spend_of(a, tx_of(cs))
}

test two_spend_second_accepts() {
  let cs = two_rotations()
  expect [_, b] = cs
  spend_of(b, tx_of(cs))
}

// the same two checkpoints with their successors in the other order of the outputs: the claims name the new places
fn two_rotations_reordered() -> List<Case> {
  [case_of(two_key(), 1, 1, 2), case_of(unwitnessed(), 1, 0, 3)]
}

fn reordered_tx(cs: List<Case>) -> Transaction {
  let t = tx_of(cs)
  expect [oa, ob, pa, pb, ch] = t.outputs
  Transaction { ..t, outputs: [ob, oa, pa, pb, ch] }
}

test reordered_change_accepts() {
  let cs = two_rotations_reordered()
  change_policy_runs(cs, reordered_tx(cs))
}

test reordered_spend_first_accepts() {
  let cs = two_rotations_reordered()
  expect [a, _] = cs
  spend_of(a, reordered_tx(cs))
}

test reordered_spend_second_accepts() {
  let cs = two_rotations_reordered()
  expect [_, b] = cs
  spend_of(b, reordered_tx(cs))
}

// ---------------------------------------------------------------------------------------------
// refusals, each attributed to its purpose; the twin above must pass for the refusal to mean anything
// ---------------------------------------------------------------------------------------------
fn without(cs: List<Case>, keep_fact: Bool, keep_change: Bool) -> Transaction {
  let t = tx_of(cs)
  let mint = list.foldl(
    cs,
    zero,
    fn(c, value) {
      value
        |> if keep_fact {
            add(_, event_policy, c.fact_name, 1)
          } else {
            fn(v) { v }
          }
        |> if keep_change {
            add(_, change_policy, c.change_name, 1)
          } else {
            fn(v) { v }
          }
    },
  )
  Transaction { ..t, mint }
}

// the checkpoint refuses without the change asset in the mint field
test spend_refuses_without_change_asset() fail {
  let cs = two_rotations()
  expect [a, _] = cs
  spend_of(a, without(cs, True, False))
}

// the change policy refuses without the fact asset in the same mint field
test change_refuses_without_fact_asset() fail {
  let cs = two_rotations()
  change_policy_runs(cs, without(cs, False, True))
}

// the claim names the other successor place: refused by the change policy and by the checkpoint
test change_refuses_wrong_successor_index() fail {
  let cs = two_rotations()
  expect [a, b] = cs
  change_policy_runs([Case { ..a, successor_index: 1 }, b], tx_of(cs))
}

test spend_refuses_swapped_outputs_first() fail {
  let cs = two_rotations()
  expect [a, _] = cs
  spend_of(a, reordered_tx(cs))
}

test spend_refuses_swapped_outputs_second() fail {
  let cs = two_rotations()
  expect [_, b] = cs
  spend_of(b, reordered_tx(cs))
}

// a positive mint under the fact policy that no claim verifies, with the empty name
test fact_refuses_unverified_empty_name() fail {
  let cs = one_rotation()
  let t = tx_of(cs)
  fact_policy(cs, Transaction { ..t, mint: add(t.mint, event_policy, #"", 1) })
}

test change_refuses_unverified_extra_name() fail {
  let cs = one_rotation()
  let t = tx_of(cs)
  change_policy_runs(
    cs,
    Transaction { ..t, mint: add(t.mint, change_policy, #"ab", 1) },
  )
}

// Burn needs no evidence: a mint field holding only burns passes the policies' burn branch
test fact_burn_accepts() {
  let t = Transaction {
    ..placeholder,
    mint: add(zero, event_policy, #"01", -1),
  }
  event_attestation.event_attestation.mint(
    0,
    builtin.constr_data(1, []),
    event_policy,
    t,
  )
}

test change_burn_accepts() {
  let t = Transaction {
    ..placeholder,
    mint: add(zero, change_policy, #"01", -1),
  }
  advance_attestation.advance_attestation.mint(
    0,
    event_policy,
    builtin.constr_data(1, []),
    change_policy,
    t,
  )
}

// a burn does not excuse a positive unverified name beside it
test burn_does_not_excuse_unverified_positive() fail {
  let t = Transaction {
    ..placeholder,
    mint: add(add(zero, event_policy, #"01", -1), event_policy, #"02", 1),
  }
  event_attestation.event_attestation.mint(
    0,
    builtin.constr_data(1, []),
    event_policy,
    t,
  )
}

// a controller signature flipped in the fact: refused by the fact policy alone
test fact_refuses_flipped_signature() fail {
  let cs = one_rotation()
  let c = only(cs)
  fact_policy([Case { ..c, fact: flip_first_signature(c.fact) }], tx_of(cs))
}

fn flip_first_signature(fact: Data) -> Data {
  let Pair(tag, fields) = builtin.un_constr_data(fact)
  expect [e, k, kt, w, t, sk, st, sigs, rc] = fields
  let sig_list = builtin.un_list_data(sigs)
  expect [first, ..rest] = sig_list
  let pair = builtin.un_list_data(first)
  expect [ix, s] = pair
  let flipped = builtin.b_data(
    builtin.cons_bytearray(
      255,
      builtin.slice_bytearray(1, 63, builtin.un_b_data(s)),
    ),
  )
  builtin.constr_data(
    tag,
    [
      e,
      k,
      kt,
      w,
      t,
      sk,
      st,
      builtin.list_data([builtin.list_data([ix, flipped]), ..rest]),
      rc,
    ],
  )
}

// ---------------------------------------------------------------------------------------------
// Rotation and freeze controls. Every refusal below has a named positive twin earlier in this file;
// under the stubs and the legacy decoding the refusals are vacuous, and the list at the end of the handoff says which.
// ---------------------------------------------------------------------------------------------

/// The mint field of the given claims, each name at the given quantity.
fn mint_of(cs: List<Case>) -> assets.Value {
  list.foldl(
    cs,
    zero,
    fn(c, value) {
      value
        |> add(event_policy, c.fact_name, 1)
        |> add(change_policy, c.change_name, 1)
    },
  )
}

/// The mint field of the transaction, with the attestations of one case at chosen quantities (0 absent).
fn mint_with(
  cs: List<Case>,
  only_first_fact: Int,
  only_first_change: Int,
) -> assets.Value {
  expect [first, ..rest] = cs
  let others = mint_of(rest)
  others
    |> add(event_policy, first.fact_name, only_first_fact)
    |> add(change_policy, first.change_name, only_first_change)
}

// R1-1: the claims name the other successor places and the mint field holds the names of exactly those claims, while the
// outputs stay as they were: the claim names verify, so a refusal can only come from the successor selection.
fn swapped_claims_original_outputs() -> (List<Case>, Transaction) {
  // derived from the matched positive transaction (`reordered_tx(claimed)`, the twin of the three controls): only the two
  // successor outputs are exchanged; the change output holdings and the mint field are those of the positive transaction
  let claimed = two_rotations_reordered()
  let positive = reordered_tx(claimed)
  expect [first, second, payee_a, payee_b, change] = positive.outputs
  (
    claimed,
    Transaction {
      ..positive,
      outputs: [second, first, payee_a, payee_b, change],
    },
  )
}

test change_refuses_matched_names_other_successor() fail {
  let (claimed, tx) = swapped_claims_original_outputs()
  change_policy_runs(claimed, tx)
}

test spend_first_refuses_matched_name_other_successor() fail {
  let (claimed, tx) = swapped_claims_original_outputs()
  expect [a, _] = claimed
  spend_of(a, tx)
}

test spend_second_refuses_matched_name_other_successor() fail {
  let (claimed, tx) = swapped_claims_original_outputs()
  expect [_, b] = claimed
  spend_of(b, tx)
}

// R1-2: one checkpoint's attestation absent, the other's retained
test spend_first_refuses_own_change_asset_absent_other_retained() fail {
  let cs = two_rotations()
  expect [a, _] = cs
  spend_of(a, Transaction { ..tx_of(cs), mint: mint_with(cs, 1, 0) })
}

// its twin: the checkpoint whose own attestation is present accepts in the same transaction
test spend_second_accepts_when_first_change_asset_absent() {
  let cs = two_rotations()
  expect [_, b] = cs
  spend_of(b, Transaction { ..tx_of(cs), mint: mint_with(cs, 1, 0) })
}

test change_refuses_one_fact_asset_absent_other_retained() fail {
  let cs = two_rotations()
  change_policy_runs(cs, Transaction { ..tx_of(cs), mint: mint_with(cs, 0, 1) })
}

test fact_refuses_one_own_name_absent_other_retained() fail {
  let cs = two_rotations()
  fact_policy(cs, Transaction { ..tx_of(cs), mint: mint_with(cs, 0, 1) })
}

// exact +1: a quantity of two is not one
test spend_refuses_change_asset_at_two() fail {
  let cs = two_rotations()
  expect [a, _] = cs
  spend_of(a, Transaction { ..tx_of(cs), mint: mint_with(cs, 1, 2) })
}

test change_refuses_change_asset_at_two() fail {
  let cs = two_rotations()
  change_policy_runs(cs, Transaction { ..tx_of(cs), mint: mint_with(cs, 1, 2) })
}

test change_refuses_fact_asset_at_two() fail {
  let cs = two_rotations()
  change_policy_runs(cs, Transaction { ..tx_of(cs), mint: mint_with(cs, 2, 1) })
}

test fact_refuses_own_name_at_two() fail {
  let cs = two_rotations()
  fact_policy(cs, Transaction { ..tx_of(cs), mint: mint_with(cs, 2, 1) })
}

// R1-3: the own-name scan of both policies, the empty name included, with the Burn branch beside it
test change_refuses_unverified_empty_name() fail {
  let cs = one_rotation()
  let t = tx_of(cs)
  change_policy_runs(
    cs,
    Transaction { ..t, mint: add(t.mint, change_policy, #"", 1) },
  )
}

test fact_issue_accepts_beside_an_unrelated_burn() {
  let cs = one_rotation()
  let t = tx_of(cs)
  fact_policy(cs, Transaction { ..t, mint: add(t.mint, event_policy, #"", -1) })
}

test change_issue_accepts_beside_an_unrelated_burn() {
  let cs = one_rotation()
  let t = tx_of(cs)
  change_policy_runs(
    cs,
    Transaction { ..t, mint: add(t.mint, change_policy, #"", -1) },
  )
}

fn burn_only(policy: PolicyId, name: ByteArray) -> Transaction {
  Transaction { ..placeholder, mint: add(zero, policy, name, -1) }
}

fn burn_and_positive(policy: PolicyId, name: ByteArray) -> Transaction {
  Transaction {
    ..placeholder,
    mint: add(add(zero, policy, name, -1), policy, #"02", 1),
  }
}

fn fact_burn(tx: Transaction) -> Bool {
  event_attestation.event_attestation.mint(
    0,
    builtin.constr_data(1, []),
    event_policy,
    tx,
  )
}

fn change_burn(tx: Transaction) -> Bool {
  advance_attestation.advance_attestation.mint(
    0,
    event_policy,
    builtin.constr_data(1, []),
    change_policy,
    tx,
  )
}

test fact_burn_empty_name_accepts() {
  fact_burn(burn_only(event_policy, #""))
}

test change_burn_empty_name_accepts() {
  change_burn(burn_only(change_policy, #""))
}

test fact_burn_empty_name_does_not_excuse_positive() fail {
  fact_burn(burn_and_positive(event_policy, #""))
}

test change_burn_empty_name_does_not_excuse_positive() fail {
  change_burn(burn_and_positive(change_policy, #""))
}

test change_burn_does_not_excuse_unverified_positive() fail {
  change_burn(burn_and_positive(change_policy, #"01"))
}

// R1-3 (second repair): the empty name as the POSITIVE entry beside a negative nonempty entry, in both Burn purposes; the
// matched pure-burn controls are `fact_burn_accepts` and `change_burn_accepts` (a nonempty burn alone)
fn burn_nonempty_and_positive_empty(policy: PolicyId) -> Transaction {
  Transaction {
    ..placeholder,
    mint: add(add(zero, policy, #"01", -1), policy, #"", 1),
  }
}

test fact_burn_refuses_positive_empty_name_beside_nonempty_burn() fail {
  fact_burn(burn_nonempty_and_positive_empty(event_policy))
}

test change_burn_refuses_positive_empty_name_beside_nonempty_burn() fail {
  change_burn(burn_nonempty_and_positive_empty(change_policy))
}

// ---------------------------------------------------------------------------------------------
// R1-G1: the freeze change policy binds the indexed successor (the frozen copy of the spent checkpoint at the
// claimed index, at the checkpoint address). Twins first; each refusal is derived from a matched positive transaction.
// ---------------------------------------------------------------------------------------------
fn two_freezes() -> List<Case> {
  [case_of(two_key(), 2, 0, 2), case_of(unwitnessed(), 2, 1, 3)]
}

fn two_freezes_reordered() -> List<Case> {
  [case_of(two_key(), 2, 1, 2), case_of(unwitnessed(), 2, 0, 3)]
}

test freeze_two_fact_accepts() {
  let cs = two_freezes()
  fact_policy(cs, tx_of(cs))
}

test freeze_two_change_accepts() {
  let cs = two_freezes()
  change_policy_runs(cs, tx_of(cs))
}

test freeze_two_spend_first_accepts() {
  let cs = two_freezes()
  expect [a, _] = cs
  spend_of(a, tx_of(cs))
}

test freeze_two_spend_second_accepts() {
  let cs = two_freezes()
  expect [_, b] = cs
  spend_of(b, tx_of(cs))
}

test freeze_reordered_change_accepts() {
  let cs = two_freezes_reordered()
  change_policy_runs(cs, reordered_tx(cs))
}

// the claims name the other successor places; the mint holds exactly their names; only the two successor outputs are
// exchanged against the matched positive transaction
fn freeze_swapped_claims_original_outputs() -> (List<Case>, Transaction) {
  let claimed = two_freezes_reordered()
  let positive = reordered_tx(claimed)
  expect [first, second, payee_a, payee_b, change] = positive.outputs
  (
    claimed,
    Transaction {
      ..positive,
      outputs: [second, first, payee_a, payee_b, change],
    },
  )
}

test freeze_change_refuses_matched_names_other_successor() fail {
  let (claimed, tx) = freeze_swapped_claims_original_outputs()
  change_policy_runs(claimed, tx)
}

test freeze_spend_refuses_matched_name_other_successor() fail {
  let (claimed, tx) = freeze_swapped_claims_original_outputs()
  expect [a, _] = claimed
  spend_of(a, tx)
}

// the output at the claimed index is the spent datum unchanged (not frozen): refused by the change policy alone
test freeze_change_refuses_an_unfrozen_successor() fail {
  let s = two_key()
  let c = case_of(s, 2, 0, 1)
  let kept = Output { ..c.successor, datum: InlineDatum(s.old_datum) }
  let t = tx_of([c])
  expect [_, payee, change] = t.outputs
  change_policy_runs([c], Transaction { ..t, outputs: [kept, payee, change] })
}

test freeze_change_refuses_a_successor_at_another_address() fail {
  let c = case_of(two_key(), 2, 0, 1)
  let away = Output {
    ..c.successor,
    address: from_verification_key(
      #"cc00cc00cc00cc00cc00cc00cc00cc00cc00cc00cc00cc00cc00cc00",
    ),
  }
  let t = tx_of([c])
  expect [_, payee, change] = t.outputs
  change_policy_runs([c], Transaction { ..t, outputs: [away, payee, change] })
}

// the change policy enforces the input relationship of the claim: a claim naming an input the transaction does not spend
test change_refuses_a_claim_naming_an_input_not_spent() fail {
  let cs = one_rotation()
  let c = only(cs)
  let t = tx_of(cs)
  change_policy_runs(cs, Transaction { ..t, inputs: [] })
}

// the current threshold of the fact: the mint field holds the name of the altered fact, so only the signers' threshold can refuse
test fact_refuses_a_current_threshold_the_signers_do_not_meet() fail {
  let cs = one_rotation()
  let c = only(cs)
  expect f: SignedFact = c.fact
  let altered = SignedFact { ..f, cur_threshold: Unweighted(3) }
  let altered_data: Data = altered
  let t = tx_of(cs)
  fact_policy(
    [Case { ..c, fact: altered_data }],
    Transaction { ..t, mint: add(zero, event_policy, signed_name(altered), 1) },
  )
}

// ---------------------------------------------------------------------------------------------
// the signing rules of the model at the fact policy: a numeric zero never authorizes and a weighted rule spans exactly
// the commitments or the keys it signs for (`Duplicity.lean` `Threshold.satisfied`, `signingValid`)
// ---------------------------------------------------------------------------------------------
fn with_facts(c: Case, edit: fn(SignedFact) -> SignedFact) -> Case {
  expect fact: SignedFact = c.fact
  let changed = edit(fact)
  Case { ..c, fact: changed, fact_name: signed_name(changed) }
}

fn fact_policy_accepts(c: Case) -> Bool {
  let cs = [c]
  fact_policy(cs, tx_of(cs))
}

test the_fact_policy_accepts_the_honest_rotation_as_the_control_of_the_signing_rules() {
  fact_policy_accepts(only(one_rotation()))
}

test a_numeric_zero_predecessor_threshold_does_not_authorize_the_rotation() {
  let c = with_facts(
    only(one_rotation()),
    fn(f) { SignedFact { ..f, spent_next_threshold: Unweighted(0) } },
  )
  !fact_policy_accepts(c)
}

test a_weighted_predecessor_rule_over_a_prefix_of_the_commitments_does_not_authorize_the_rotation() {
  let c = with_facts(
    only(one_rotation()),
    fn(f) {
      SignedFact {
        ..f,
        spent_next_threshold: Weighted([[Weight { num: 1, den: 1 }]]),
      }
    },
  )
  !fact_policy_accepts(c)
}

test a_numeric_zero_current_threshold_does_not_authorize_the_rotation() {
  let c = with_facts(
    only(one_rotation()),
    fn(f) { SignedFact { ..f, cur_threshold: Unweighted(0) } },
  )
  !fact_policy_accepts(c)
}

fn joint_change(
  cases: List<Case>,
  outgoing: List<(Int, ByteArray)>,
  tx: Transaction,
) -> Bool {
  let entries = list.map(
    cases,
    fn(c) {
      let claim = builtin.constr_data(
        0,
        [c.envelope, builtin.i_data(c.successor_index)],
      )
      let proof: Data = outgoing
      builtin.constr_data(0, [claim, proof])
    },
  )
  let redeemer = builtin.constr_data(0, [builtin.list_data(entries)])
  advance_attestation.joint_advance.mint(
    application(),
    joint_registry(),
    event_policy,
    redeemer,
    change_policy,
    tx,
  )
}

fn joint_registry() -> RegistryIdentity {
  RegistryIdentity { policy: sv.state_policy, name: sv.registry_name }
}

fn joint_tx(cases: List<Case>, faults: Int) -> Transaction {
  Transaction {
    ..tx_of(cases),
    reference_inputs: [
      joint_config_input(joint_registry(), Script(sv.checkpoint_policy), faults),
    ],
  }
}

test joint_rotation_requires_the_creation_record() fail {
  let cs = one_rotation()
  joint_change(cs, handover_receipts(), tx_of(cs))
}

fn change_with_record(record: Input) -> Bool {
  let cases = one_rotation()
  let tx = tx_of(cases)
  joint_change(
    cases,
    handover_receipts(),
    Transaction { ..tx, reference_inputs: [record] },
  )
}

test joint_rotation_rejects_a_foreign_registry_record() fail {
  change_with_record(
    joint_config_input(
      requests.foreign_registry(),
      Script(sv.checkpoint_policy),
      0,
    ),
  )
}

test joint_rotation_rejects_a_foreign_checkpoint_credential() fail {
  change_with_record(
    joint_config_input(joint_registry(), Script(event_policy), 0),
  )
}

test joint_rotation_rejects_a_record_at_another_address() fail {
  let record = joint_config_input(
    joint_registry(),
    Script(sv.checkpoint_policy),
    0,
  )
  change_with_record(
    Input {
      ..record,
      output: Output { ..record.output, address: from_script(event_policy) },
    },
  )
}

test joint_rotation_rejects_an_extra_asset_in_the_record() fail {
  let record = joint_config_input(
    joint_registry(),
    Script(sv.checkpoint_policy),
    0,
  )
  change_with_record(
    Input {
      ..record,
      output: Output {
        ..record.output,
        value: add(record.output.value, event_policy, #"01", 1),
      },
    },
  )
}

fn handover_receipts() -> List<(Int, ByteArray)> {
  expect [(_, removed), ..] = receipts.v7_cut_witness_receipt_evidence.wit_receipts
  expect [(_, retained), ..] = receipts.pos_adv_wit_2key_evidence.wit_receipts
  [(0, removed), (1, retained)]
}

test joint_rotation_requires_outgoing_receipts() fail {
  joint_change(one_rotation(), [], joint_tx(one_rotation(), 0))
}

test joint_freeze_requires_outgoing_receipts() fail {
  joint_change(one_freeze(), [], joint_tx(one_freeze(), 0))
}

test joint_rotation_accepts_removed_and_retained_signers() {
  let cs = one_rotation()
  fact_policy(cs, joint_tx(cs, 0)) && joint_change(
    cs,
    handover_receipts(),
    joint_tx(cs, 0),
  ) && spend_of(only(cs), joint_tx(cs, 0))
}

test joint_freeze_accepts_removed_and_retained_signers() {
  let cs = one_freeze()
  fact_policy(cs, joint_tx(cs, 0)) && joint_change(
    cs,
    handover_receipts(),
    joint_tx(cs, 0),
  ) && spend_of(only(cs), joint_tx(cs, 0))
}

test joint_rotation_enforces_the_creation_fault_bound() fail {
  joint_change(one_rotation(), handover_receipts(), joint_tx(one_rotation(), 1))
}

/// Concrete openings of the signed histories exported by JointWitnessVectors.
type WitnessEvent {
  aid: ByteArray,
  sn: Int,
  raw: ByteArray,
  current: List<ByteArray>,
  next: List<ByteArray>,
  roster: List<ByteArray>,
  tally: Int,
  cuts: List<ByteArray>,
  adds: List<ByteArray>,
  controllers: List<(Int, ByteArray)>,
  incoming: List<(Int, ByteArray)>,
  outgoing: List<(Int, ByteArray)>,
}

fn event_datum(event: WitnessEvent) -> Data {
  expect CheckpointLive { born_at, refund_to, .. } = datum.read(
    sv.two_key_old_datum(),
  )
  datum.write(
    CheckpointLive {
      aid: event.aid,
      sn: event.sn,
      epoch: event.sn,
      poisoned: False,
      frozen: False,
      born_at,
      refund_to,
      topped_up: False,
      keys: KeyMaterial {
        cur_keys: list.map(event.current, qb64_verkey),
        cur_threshold: Unweighted(1),
        next_keys: event.next,
        next_threshold: Unweighted(1),
        witnesses: event.roster,
        toad: event.tally,
      },
    },
  )
}

/// Each of the three ledger purposes judges the same candidate transaction.
fn witness_step(bound: Int, prior: WitnessEvent, event: WitnessEvent) -> Bool {
  let evidence: AdvanceEvidence = AdvanceEvidence {
    event_bytes: event.raw,
    ctrl_sigs: event.controllers,
    wit_receipts: event.incoming,
    wit_cut: event.cuts,
    wit_add: event.adds,
  }
  let fact = SignedFact {
    event_bytes: event.raw,
    cur_keys: event.current,
    cur_threshold: Unweighted(1),
    witnesses: event.roster,
    toad: event.tally,
    spent_next_keys: prior.next,
    spent_next_threshold: Unweighted(1),
    ctrl_sigs: event.controllers,
    wit_receipts: event.incoming,
  }
  let identity = RegistryIdentity {
    policy: sv.state_policy,
    name: sv.registry_name,
  }
  let scenario = Scenario {
    ..two_key(),
    old_datum: event_datum(prior),
    new_datum: event_datum(event),
    token_name: active_token_name(identity, event.aid),
    fact_name: signed_name(fact),
    fact,
    evidence,
  }
  let c = case_of(scenario, 1, 0, 1)
  let tx = joint_tx([c], bound)
  fact_policy([c], tx) && joint_change([c], event.outgoing, tx) && spend_of(
    c,
    tx,
  )
}

fn witness_booking(event: WitnessEvent) -> Bool {
  expect Some(digest) = aid_digest(event.aid)
  let state = KeyStateView {
    cesr_aid: digest,
    cur_keys: event.current,
    cur_threshold: Unweighted(1),
    next_keys: event.next,
    next_threshold: Unweighted(1),
    witnesses: event.roster,
    toad: event.tally,
    seq: 0,
    native_sn: 0,
  }
  let evidence = RegistrationEvidence {
    event_bytes: event.raw,
    ctrl_sigs: event.controllers,
    wit_receipts: event.incoming,
  }
  let inception = Inception { state, evidence }
  let base = booking_of([inception], [(0, inception)])
  let tx = Transaction {
    ..base,
    reference_inputs: [
      joint_config_input(requests.registry(), cfg.checkpoint_credential, 1),
    ],
  }
  booking_attestation.witnessed_booking.mint(
    hash_proof_policy,
    d_reg,
    attestation_redeemer(tx),
    requests.attestation_policy(),
    tx,
  )
}

/// The two-key checkpoint as claimed or suspended on a rotation at `sn` with `digest`; the advance is to sn 1.
fn recorded_at(form: Int, sn: Int, digest: ByteArray) -> Scenario {
  recorded_over(two_key(), form, sn, digest)
}

/// The same, over a checkpoint other than the two-key one at its start.
fn recorded_over(s: Scenario, form: Int, sn: Int, digest: ByteArray) -> Scenario {
  let live = datum.read(s.old_datum)
  let old_datum = if form == 0 {
    datum.write_suspension(
      CheckpointClaimed {
        live,
        claim: SuspensionClaim {
          suspender: #"60bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
          sn,
          digest,
          opened_at: 1_800_000_000_000,
          stake: 22_000_000,
        },
      },
    )
  } else {
    datum.write_suspension(
      CheckpointSuspended { live, rotation: RecordedRotation { sn, digest } },
    )
  }
  Scenario { ..s, old_datum }
}

fn advanced_event_digest() -> ByteArray {
  expect e: AdvanceEvidence = sv.two_key_evidence()
  blake2b_256(e.event_bytes)
}

fn advance_from(s: Scenario) -> Bool {
  let cases = [case_of(s, 1, 0, 1)]
  change_policy_runs(cases, tx_of(cases))
}

test claimed_advance_with_the_recorded_event_accepts() {
  advance_from(recorded_at(0, 1, advanced_event_digest()))
}

test claimed_advance_with_another_event_at_the_claimed_number_accepts() {
  advance_from(recorded_at(0, 1, sv.two_key_fact_name))
}

test claimed_advance_at_another_number_is_not_compared() {
  advance_from(recorded_at(0, 2, sv.two_key_fact_name))
}

test suspended_advance_with_the_recorded_event_accepts() {
  advance_from(recorded_at(1, 1, advanced_event_digest()))
}

test suspended_advance_with_another_event_at_the_recorded_number_is_refused() {
  !advance_from(recorded_at(1, 1, sv.two_key_fact_name))
}

test claimed_fact_accepts() {
  let cases = [case_of(recorded_at(0, 1, advanced_event_digest()), 1, 0, 1)]
  fact_policy(cases, tx_of(cases))
}

/// The mint without what the fact policy mints: the transaction as built by a submitter that never got the fact.
fn without_fact(mint: assets.Value) -> assets.Value {
  list.foldl(
    assets.flatten(mint),
    zero,
    fn(entry, kept) {
      let (policy, name, quantity) = entry
      if policy == event_policy {
        kept
      } else {
        add(kept, policy, name, quantity)
      }
    },
  )
}

/// A protected advance of the two-key checkpoint by its rotation, the checkpoint in the form `form` (0 claimed, 1
/// suspended on the rotation's sequence number, 2 base), given the outgoing receipts presented, whether the
/// recorded digest is that of the rotation and whether the fact asset is in the mint. Every transaction is the honest
/// one but for the arguments.
fn joint_run(
  form: Int,
  receipts: List<(Int, ByteArray)>,
  recorded: Bool,
  minted: Bool,
) -> Bool {
  let digest = if recorded {
    advanced_event_digest()
  } else {
    sv.two_key_fact_name
  }
  let s = if form == 2 {
    two_key()
  } else {
    recorded_at(form, 1, digest)
  }
  let cases = [case_of(s, 1, 0, 1)]
  let base = joint_tx(cases, 0)
  let mint = if minted {
    base.mint
  } else {
    without_fact(base.mint)
  }
  joint_change(cases, receipts, Transaction { ..base, mint })
}

/// A claim on the rotation at 4 refuted by the rotation at 1 that precedes it, the keys reused: the protected change
/// policy over a claimed checkpoint, given the receipts of the outgoing quorum and whether the fact asset is minted.
fn joint_earlier(receipts: List<(Int, ByteArray)>, minted: Bool) -> Bool {
  let cases = [case_of(recorded_at(0, 4, sv.two_key_fact_name), 1, 0, 1)]
  let base = joint_tx(cases, 0)
  let mint = if minted {
    base.mint
  } else {
    without_fact(base.mint)
  }
  joint_change(cases, receipts, Transaction { ..base, mint })
}

/// The protected change policy over the rotation, with the receipts of the outgoing quorum, from the checkpoint `s`.
fn joint_at(s: Scenario) -> Bool {
  let cases = [case_of(s, 1, 0, 1)]
  joint_change(cases, handover_receipts(), joint_tx(cases, 0))
}

/// The checkpoint already at the rotation's own sequence number: the tip, with nothing earlier to refute.
fn at_the_tip() -> Scenario {
  let s = two_key()
  expect  
      CheckpointLive {
        aid,
        epoch,
        poisoned,
        frozen,
        born_at,
        refund_to,
        topped_up,
        keys,
        ..
      }
    = datum.read(s.old_datum)
  Scenario {
    ..s,
    old_datum: datum.write(
      CheckpointLive {
        aid,
        sn: 1,
        epoch,
        poisoned,
        frozen,
        born_at,
        refund_to,
        topped_up,
        keys,
      },
    ),
  }
}

/// A key that opens none of the commitments of the two-key log.
const unopened: ByteArray =
  #"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

/// The two-key checkpoint committing to next keys that the rotation's signers do not open.
fn committing_to_unopened_keys() -> Scenario {
  let s = two_key()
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
    = datum.read(s.old_datum)
  let next_keys = list.map(keys.next_keys, fn(_) { unopened })
  Scenario {
    ..s,
    old_datum: datum.write(
      CheckpointLive {
        aid,
        sn,
        epoch,
        poisoned,
        frozen,
        born_at,
        refund_to,
        topped_up,
        keys: KeyMaterial { ..keys, next_keys },
      },
    ),
  }
}

/// A rotation earlier than the claim at 4. The edit is the one difference from the honest rotation.
fn earlier_case(s: Scenario, edit: fn(Case) -> Case) -> List<Case> {
  [edit(case_of(recorded_over(s, 0, 4, sv.two_key_fact_name), 1, 0, 1))]
}

/// The fact policy over that rotation and the mint of its fact.
fn earlier_fact(s: Scenario, edit: fn(Case) -> Case) -> Bool {
  let cs = earlier_case(s, edit)
  fact_policy(cs, tx_of(cs))
}

/// The change policy over that rotation, its fact and its attestation in the mint.
fn earlier_change(s: Scenario, edit: fn(Case) -> Case) -> Bool {
  let cs = earlier_case(s, edit)
  change_policy_runs(cs, tx_of(cs))
}

fn flipped_signature(c: Case) -> Case {
  Case { ..c, fact: flip_first_signature(c.fact) }
}

/// The fact reveals the keys the checkpoint commits to, which the signers do not open: the fact is over the same
/// checkpoint, and its name is the one derived from the spent keys.
fn revealing_unopened_keys(c: Case) -> Case {
  with_facts(
    c,
    fn(f) {
      SignedFact {
        ..f,
        spent_next_keys: list.map(f.spent_next_keys, fn(_) { unopened }),
      }
    },
  )
}

fn as_it_is(c: Case) -> Case {
  c
}

/// A claim records the digest of the rotation it claims, and no advance is held
/// to it: the confirmed rotation at the claimed number refutes the claim
/// whatever its event.
test a_claimed_checkpoint_takes_another_event_at_the_claimed_number() {
  joint_run(0, handover_receipts(), False, True)
}

/// A suspension is lifted by the event it was settled on and by no other.
test a_suspended_checkpoint_refuses_another_event_at_the_settled_number() fail {
  joint_run(1, handover_receipts(), False, True)
}

// Joint confirmation rows generated by scripts/checkpoint-suspension-vectors.mjs from the Lean suspension rows.

/// Receipts of the outgoing quorum that its witnesses signed over the bytes of another event.
fn receipts_over_another_event() -> List<(Int, ByteArray)> {
  [
    (
      0,
      #"dd9bb0d057116b8c306526ac1511ede618cc5f0724ed0baf0a0faed5e372c1751403044dcde1f90338b36665b22bd5817fb9e646a0c0a3542cc1be301839c40f",
    ),
    (
      1,
      #"adedd196a2a6cb824f68fd9a5e508256e779f43dd4c51f81001033af401810b940b68e17867bd74967b468a0098ae7c2b7290c6ecf76d36fdbac2e32d673f701",
    ),
  ]
}

test row_10_base_rotate_joint_refused() fail {
  joint_run(2, [], True, True)
}

test row_21_reused_keys_refutation_refute_joint_refused() fail {
  joint_run(0, receipts_over_another_event(), True, True)
}

test row_22_reused_keys_refutation_rotate_joint_refused() fail {
  joint_run(0, [], True, True)
}

test row_32_reused_keys_refused_refute_joint_refused() fail {
  joint_run(0, receipts_over_another_event(), True, True)
}

test row_33_reused_keys_refused_refute_joint_refused() fail {
  joint_run(0, receipts_over_another_event(), True, True)
}

test row_38_reused_keys_refused_lift_joint_refused() fail {
  joint_run(1, receipts_over_another_event(), True, True)
}

test row_42_reused_keys_refused_refute_policy_holds() {
  joint_run(0, handover_receipts(), False, True)
}

test row_73_any_number_advance_rotate_policy_holds() {
  joint_run(0, handover_receipts(), False, True)
}

test row_75_wrong_advance_rotate_joint_refused() fail {
  joint_run(0, [], True, True)
}

test row_76_wrong_advance_rotate_joint_refused() fail {
  joint_run(0, handover_receipts(), True, False)
}

test row_77_wrong_advance_rotate_joint_refused() fail {
  joint_run(0, [], True, True)
}

test row_78_wrong_refutation_refute_joint_refused() fail {
  joint_run(0, receipts_over_another_event(), True, True)
}

test row_79_wrong_refutation_refute_joint_refused() fail {
  joint_run(0, receipts_over_another_event(), True, True)
}

test row_80_wrong_refutation_refute_joint_refused() fail {
  joint_run(0, [], True, True)
}

test row_81_wrong_refutation_refute_joint_refused() fail {
  joint_run(0, handover_receipts(), True, False)
}

test row_92_late_lift_lift_joint_refused() fail {
  joint_run(1, [], True, True)
}

test row_98_wrong_lift_lift_joint_refused() fail {
  joint_run(1, handover_receipts(), False, True)
}

test row_99_wrong_lift_lift_joint_refused() fail {
  joint_run(1, receipts_over_another_event(), False, True)
}

test row_100_wrong_lift_lift_joint_refused() fail {
  joint_run(1, receipts_over_another_event(), True, True)
}

test row_101_wrong_lift_lift_joint_refused() fail {
  joint_run(1, [], True, True)
}

test row_112_refute_clock_refute_joint_refused() fail {
  joint_run(0, [], True, True)
}

test row_116_advance_clock_rotate_joint_refused() fail {
  joint_run(0, [], True, True)
}

test row_87_confirmed_joint_refused() fail {
  joint_run(0, [], True, True)
}

test row_88_confirmed_joint_holds() {
  joint_run(0, handover_receipts(), True, True)
}

test row_89_confirmed_joint_holds() {
  joint_run(0, handover_receipts(), True, True)
}

test row_90_confirmed_joint_refused() fail {
  joint_run(0, receipts_over_another_event(), True, True)
}

test row_91_confirmed_joint_refused() fail {
  joint_run(0, handover_receipts(), True, False)
}

test row_110_refute_clock_joint_refused() fail {
  joint_run(0, [], True, True)
}

test row_111_refute_clock_joint_holds() {
  joint_run(0, handover_receipts(), True, True)
}

test row_114_advance_clock_joint_refused() fail {
  joint_run(0, [], True, True)
}

test row_115_advance_clock_joint_holds() {
  joint_run(0, handover_receipts(), True, True)
}

test row_27_reused_keys_refused_refute_joint_refused() fail {
  joint_earlier([], True)
}

test row_28_reused_keys_refused_refute_joint_refused() fail {
  joint_earlier([], True)
}

test row_29_reused_keys_refused_refute_joint_holds() {
  joint_earlier(handover_receipts(), True)
}

test row_30_reused_keys_refused_refute_joint_refused() fail {
  joint_earlier(receipts_over_another_event(), True)
}

test row_31_reused_keys_refused_refute_joint_refused() fail {
  joint_earlier(handover_receipts(), False)
}

test row_39_reused_keys_refused_refute_tip_refused() {
  !joint_at(recorded_over(at_the_tip(), 0, 2, sv.two_key_fact_name))
}

test row_39_reused_keys_refused_refute_tip_one_above_holds() {
  joint_at(recorded_at(0, 2, sv.two_key_fact_name))
}

test row_74_wrong_advance_rotate_tip_refused() {
  !joint_at(recorded_over(at_the_tip(), 0, 2, sv.two_key_fact_name))
}

test row_74_wrong_advance_rotate_tip_one_above_holds() {
  joint_at(recorded_at(0, 2, sv.two_key_fact_name))
}

test row_43_reused_keys_refused_refute_fact_refused() {
  !earlier_fact(two_key(), flipped_signature)
}

test row_43_reused_keys_refused_refute_change_holds() {
  earlier_change(two_key(), flipped_signature)
}

test row_44_reused_keys_refused_refute_fact_refused() {
  !earlier_fact(committing_to_unopened_keys(), revealing_unopened_keys)
}

test row_44_reused_keys_refused_refute_change_holds() {
  earlier_change(committing_to_unopened_keys(), revealing_unopened_keys)
}

test row_45_reused_keys_refutation_refute_fact_holds() {
  earlier_fact(two_key(), as_it_is)
}

test row_45_reused_keys_refutation_refute_change_holds() {
  earlier_change(two_key(), as_it_is)
}

test joint_run_form_0_control_holds() {
  joint_run(0, handover_receipts(), True, True)
}

test joint_run_form_1_control_holds() {
  joint_run(1, handover_receipts(), True, True)
}

test joint_run_form_2_control_holds() {
  joint_run(2, handover_receipts(), True, True)
}

// End of the generated joint confirmation rows.

// Cases generated by scripts/joint-witness-vectors.mjs from the signed Lean histories.

const opening_0: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 0,
    raw: #"7b2276223a224b45524931304a534f4e3030303231355f222c2274223a22696370222c2264223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2230222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2235222c2262223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c2263223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    tally: 5,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"5ac06bb3a6046342a6d8699a6003cca13dd9fd12b75853b0cef6516a0abf9a43d66afa85b3cdb6a2c9f22e4dd12fd80237bd47c0cc768ffb956af1d9b0ae5805",
      ),
    ],
    incoming: [
      (
        0,
        #"359d27f6333d6777d829b00fffd9a7174a04b247063e5feb9901c14b36f564ecdb48fb1d96e4baf471165df60c8bc3cc9f7dc38036eb66603b37c02fe953e10f",
      ),
      (
        1,
        #"10d036d6b382011916f57b93e6590865a3c62376e912e77ea49e200fd2e7571cbc5aebdfac53f8ed0006e9801866964f18f2c5cee5a439eab30c0b157997930f",
      ),
      (
        2,
        #"884124f4716b36ad75cdea04bd2561328ab0fc60e0e58f90cf92f9499f816c3ae07d9800b049b4bed2fc66439fabf8986ad6f78e86ec874d30b8760ab02cce0a",
      ),
      (
        3,
        #"6ea737a59bcda6f43cb6f3d06c8c2693ad78ef49d59c395e9ae96ccf7f4be29243f3a2290d07a39dfc6918d094227b806653ee45427babdfe48bc5edaba89709",
      ),
      (
        4,
        #"3abefed530c36ded1e6d2884f3d664d403514e1c1db293cba5f6dfb76e405a97b26beb44094e93e539fe31a455b5d3d4731883261426a8e8ab3b92290431e704",
      ),
    ],
    outgoing: [],
  }

const opening_1: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 1,
    raw: #"7b2276223a224b45524931304a534f4e3030303264365f222c2274223a22726f74222c2264223a224549684f4f39524c6631415f736874344e676d36515a496d6c326259446f6b4138567866356e6f6646346966222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2231222c2270223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c226261223a5b2242504431695a615a456d4d3370414d4a57344a453962646b4e76355f31374a5f5a687168394c38695f6e6d44222c22424c323877347566657a515f6e6f65534c52346c31583278615953575768343438576c50324761334a4a4346222c22424e4256722d56676a6974345359636c556e70697630776a4f4c366d3550464a6f62546b75414d713746344a225d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    tally: 1,
    cuts: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    adds: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    controllers: [
      (
        0,
        #"3ed5b7018678b400c87f470c9a85231b55c19d5076ce4856d1f2936ab9b9dc8a73b5b8da795c4734ce8e4ebe9435bc0358abb07994cd40f59455981197645f0b",
      ),
    ],
    incoming: [
      (
        0,
        #"35bbbdf06ed12d1dbd2390593a8bf1b00b20c9d90c19ecfe751381b282c1eec7dee21039f76c10e4bdefb3a1b963d77510f012c2e7949cd5c9298595d7d62d0c",
      ),
    ],
    outgoing: [
      (
        0,
        #"d9da310db3bbf063bde7d29b07f519e6b767b9176654e547fb22935ef5232f21dc9246b425979344fbc7bfdbd5543344c6d1f324a600e58cdc9d73d0edaac50d",
      ),
      (
        1,
        #"778543b64be748fd4f06c06259b25bc2d7647699c2bbfbda190b4f2bc37e41d1b38766d4b281c2827d3e521af9564fa24de1f45ca6cf51567225335ac4685d0a",
      ),
      (
        2,
        #"e8bbb48ee629e1953f22470dd75cb9e460ba5edb8f114ffa8bffaeec8ea8334bf649713bce5c50237c709e4f097f0842ef4ba398cccb2a782c94e1578860e50e",
      ),
      (
        3,
        #"c4460714265dd9278660100253b4482c6f3a697329a16fbc1e638222c2f4478322865cf310ae36ddd42ca776a6e1ddd76f7e8df7c19255c4f57bbe5abfffb10f",
      ),
    ],
  }

const opening_2: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 1,
    raw: #"7b2276223a224b45524931304a534f4e3030303264365f222c2274223a22726f74222c2264223a224549684f4f39524c6631415f736874344e676d36515a496d6c326259446f6b4138567866356e6f6646346966222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2231222c2270223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c226261223a5b2242504431695a615a456d4d3370414d4a57344a453962646b4e76355f31374a5f5a687168394c38695f6e6d44222c22424c323877347566657a515f6e6f65534c52346c31583278615953575768343438576c50324761334a4a4346222c22424e4256722d56676a6974345359636c556e70697630776a4f4c366d3550464a6f62546b75414d713746344a225d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    tally: 1,
    cuts: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    adds: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    controllers: [
      (
        0,
        #"3ed5b7018678b400c87f470c9a85231b55c19d5076ce4856d1f2936ab9b9dc8a73b5b8da795c4734ce8e4ebe9435bc0358abb07994cd40f59455981197645f0b",
      ),
    ],
    incoming: [
      (
        0,
        #"35bbbdf06ed12d1dbd2390593a8bf1b00b20c9d90c19ecfe751381b282c1eec7dee21039f76c10e4bdefb3a1b963d77510f012c2e7949cd5c9298595d7d62d0c",
      ),
    ],
    outgoing: [
      (
        0,
        #"007e346aea4332ea190ad155119e133c10a2a9be1ed198b0a530c9f42d9e3484b14060fbedff69bd61a038f77679ad5cac1c4f7aad1755b51b7d53952ef67b05",
      ),
      (
        1,
        #"0bd365fcf2536595afcaef21899dbf4e79bab1e08cf2087f8d730dd1c6cad5aba9bc1981377e9dc3398825639c36679fc4d471005cbe1d0d62d874a555d4ec04",
      ),
      (
        2,
        #"8a1619b318eb3fca07f4ad9cbfeac4d72ad84af21413c4d9012dd1fd68f917dab072abb86ca1940e37cd434e7c5085d09e47a9a5d95c3352e681b4bfdb68870b",
      ),
      (
        3,
        #"5aa6fd22da8a8f6878121b0d88916e3f0d17fa86ec5302e9aea97a38c02f21f31898258f18d881565e81bdeea3697fc61bd85061c1d9eaf9cb3ad3acd9a66600",
      ),
    ],
  }

const opening_3: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 1,
    raw: #"7b2276223a224b45524931304a534f4e3030303264365f222c2274223a22726f74222c2264223a224549684f4f39524c6631415f736874344e676d36515a496d6c326259446f6b4138567866356e6f6646346966222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2231222c2270223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c226261223a5b2242504431695a615a456d4d3370414d4a57344a453962646b4e76355f31374a5f5a687168394c38695f6e6d44222c22424c323877347566657a515f6e6f65534c52346c31583278615953575768343438576c50324761334a4a4346222c22424e4256722d56676a6974345359636c556e70697630776a4f4c366d3550464a6f62546b75414d713746344a225d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    tally: 1,
    cuts: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    adds: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    controllers: [
      (
        0,
        #"3ed5b7018678b400c87f470c9a85231b55c19d5076ce4856d1f2936ab9b9dc8a73b5b8da795c4734ce8e4ebe9435bc0358abb07994cd40f59455981197645f0b",
      ),
    ],
    incoming: [
      (
        0,
        #"35bbbdf06ed12d1dbd2390593a8bf1b00b20c9d90c19ecfe751381b282c1eec7dee21039f76c10e4bdefb3a1b963d77510f012c2e7949cd5c9298595d7d62d0c",
      ),
    ],
    outgoing: [],
  }

const opening_4: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 1,
    raw: #"7b2276223a224b45524931304a534f4e3030303264365f222c2274223a22726f74222c2264223a224549684f4f39524c6631415f736874344e676d36515a496d6c326259446f6b4138567866356e6f6646346966222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2231222c2270223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c226261223a5b2242504431695a615a456d4d3370414d4a57344a453962646b4e76355f31374a5f5a687168394c38695f6e6d44222c22424c323877347566657a515f6e6f65534c52346c31583278615953575768343438576c50324761334a4a4346222c22424e4256722d56676a6974345359636c556e70697630776a4f4c366d3550464a6f62546b75414d713746344a225d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    tally: 1,
    cuts: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    adds: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    controllers: [
      (
        0,
        #"3ed5b7018678b400c87f470c9a85231b55c19d5076ce4856d1f2936ab9b9dc8a73b5b8da795c4734ce8e4ebe9435bc0358abb07994cd40f59455981197645f0b",
      ),
    ],
    incoming: [],
    outgoing: [
      (
        0,
        #"d9da310db3bbf063bde7d29b07f519e6b767b9176654e547fb22935ef5232f21dc9246b425979344fbc7bfdbd5543344c6d1f324a600e58cdc9d73d0edaac50d",
      ),
      (
        1,
        #"778543b64be748fd4f06c06259b25bc2d7647699c2bbfbda190b4f2bc37e41d1b38766d4b281c2827d3e521af9564fa24de1f45ca6cf51567225335ac4685d0a",
      ),
      (
        2,
        #"e8bbb48ee629e1953f22470dd75cb9e460ba5edb8f114ffa8bffaeec8ea8334bf649713bce5c50237c709e4f097f0842ef4ba398cccb2a782c94e1578860e50e",
      ),
      (
        3,
        #"c4460714265dd9278660100253b4482c6f3a697329a16fbc1e638222c2f4478322865cf310ae36ddd42ca776a6e1ddd76f7e8df7c19255c4f57bbe5abfffb10f",
      ),
    ],
  }

const opening_5: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 1,
    raw: #"7b2276223a224b45524931304a534f4e3030303264365f222c2274223a22726f74222c2264223a224549684f4f39524c6631415f736874344e676d36515a496d6c326259446f6b4138567866356e6f6646346966222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2231222c2270223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c226261223a5b2242504431695a615a456d4d3370414d4a57344a453962646b4e76355f31374a5f5a687168394c38695f6e6d44222c22424c323877347566657a515f6e6f65534c52346c31583278615953575768343438576c50324761334a4a4346222c22424e4256722d56676a6974345359636c556e70697630776a4f4c366d3550464a6f62546b75414d713746344a225d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    tally: 1,
    cuts: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    adds: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    controllers: [
      (
        0,
        #"3ed5b7018678b400c87f470c9a85231b55c19d5076ce4856d1f2936ab9b9dc8a73b5b8da795c4734ce8e4ebe9435bc0358abb07994cd40f59455981197645f0b",
      ),
    ],
    incoming: [
      (
        0,
        #"35bbbdf06ed12d1dbd2390593a8bf1b00b20c9d90c19ecfe751381b282c1eec7dee21039f76c10e4bdefb3a1b963d77510f012c2e7949cd5c9298595d7d62d0c",
      ),
    ],
    outgoing: [
      (
        0,
        #"d9da310db3bbf063bde7d29b07f519e6b767b9176654e547fb22935ef5232f21dc9246b425979344fbc7bfdbd5543344c6d1f324a600e58cdc9d73d0edaac50d",
      ),
      (
        0,
        #"d9da310db3bbf063bde7d29b07f519e6b767b9176654e547fb22935ef5232f21dc9246b425979344fbc7bfdbd5543344c6d1f324a600e58cdc9d73d0edaac50d",
      ),
      (
        1,
        #"778543b64be748fd4f06c06259b25bc2d7647699c2bbfbda190b4f2bc37e41d1b38766d4b281c2827d3e521af9564fa24de1f45ca6cf51567225335ac4685d0a",
      ),
      (
        2,
        #"e8bbb48ee629e1953f22470dd75cb9e460ba5edb8f114ffa8bffaeec8ea8334bf649713bce5c50237c709e4f097f0842ef4ba398cccb2a782c94e1578860e50e",
      ),
    ],
  }

const opening_6: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 1,
    raw: #"7b2276223a224b45524931304a534f4e3030303136305f222c2274223a22726f74222c2264223a2245474d5036574a326c68304175655642305a307638634a7646724d345a776f76666a667a667656416a353748222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2231222c2270223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b5d2c226261223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    tally: 1,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"783b2775e819c701e67cab1ecc6253a41537208de768425ad1b04c9252b233860a3429ee889eccc0dbea44538937c5586abd18b1bd9515187c97c1ae21166e00",
      ),
    ],
    incoming: [
      (
        0,
        #"007e346aea4332ea190ad155119e133c10a2a9be1ed198b0a530c9f42d9e3484b14060fbedff69bd61a038f77679ad5cac1c4f7aad1755b51b7d53952ef67b05",
      ),
    ],
    outgoing: [
      (
        0,
        #"007e346aea4332ea190ad155119e133c10a2a9be1ed198b0a530c9f42d9e3484b14060fbedff69bd61a038f77679ad5cac1c4f7aad1755b51b7d53952ef67b05",
      ),
    ],
  }

const opening_7: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 1,
    raw: #"7b2276223a224b45524931304a534f4e3030303136305f222c2274223a22726f74222c2264223a2245474d5036574a326c68304175655642305a307638634a7646724d345a776f76666a667a667656416a353748222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2231222c2270223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b5d2c226261223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    tally: 1,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"783b2775e819c701e67cab1ecc6253a41537208de768425ad1b04c9252b233860a3429ee889eccc0dbea44538937c5586abd18b1bd9515187c97c1ae21166e00",
      ),
    ],
    incoming: [
      (
        0,
        #"007e346aea4332ea190ad155119e133c10a2a9be1ed198b0a530c9f42d9e3484b14060fbedff69bd61a038f77679ad5cac1c4f7aad1755b51b7d53952ef67b05",
      ),
      (
        1,
        #"0bd365fcf2536595afcaef21899dbf4e79bab1e08cf2087f8d730dd1c6cad5aba9bc1981377e9dc3398825639c36679fc4d471005cbe1d0d62d874a555d4ec04",
      ),
      (
        2,
        #"8a1619b318eb3fca07f4ad9cbfeac4d72ad84af21413c4d9012dd1fd68f917dab072abb86ca1940e37cd434e7c5085d09e47a9a5d95c3352e681b4bfdb68870b",
      ),
      (
        3,
        #"5aa6fd22da8a8f6878121b0d88916e3f0d17fa86ec5302e9aea97a38c02f21f31898258f18d881565e81bdeea3697fc61bd85061c1d9eaf9cb3ad3acd9a66600",
      ),
    ],
    outgoing: [
      (
        0,
        #"007e346aea4332ea190ad155119e133c10a2a9be1ed198b0a530c9f42d9e3484b14060fbedff69bd61a038f77679ad5cac1c4f7aad1755b51b7d53952ef67b05",
      ),
      (
        1,
        #"0bd365fcf2536595afcaef21899dbf4e79bab1e08cf2087f8d730dd1c6cad5aba9bc1981377e9dc3398825639c36679fc4d471005cbe1d0d62d874a555d4ec04",
      ),
      (
        2,
        #"8a1619b318eb3fca07f4ad9cbfeac4d72ad84af21413c4d9012dd1fd68f917dab072abb86ca1940e37cd434e7c5085d09e47a9a5d95c3352e681b4bfdb68870b",
      ),
      (
        3,
        #"5aa6fd22da8a8f6878121b0d88916e3f0d17fa86ec5302e9aea97a38c02f21f31898258f18d881565e81bdeea3697fc61bd85061c1d9eaf9cb3ad3acd9a66600",
      ),
    ],
  }

const opening_8: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 1,
    raw: #"7b2276223a224b45524931304a534f4e3030303264365f222c2274223a22726f74222c2264223a224549684f4f39524c6631415f736874344e676d36515a496d6c326259446f6b4138567866356e6f6646346966222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2231222c2270223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c226261223a5b2242504431695a615a456d4d3370414d4a57344a453962646b4e76355f31374a5f5a687168394c38695f6e6d44222c22424c323877347566657a515f6e6f65534c52346c31583278615953575768343438576c50324761334a4a4346222c22424e4256722d56676a6974345359636c556e70697630776a4f4c366d3550464a6f62546b75414d713746344a225d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    tally: 1,
    cuts: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    adds: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    controllers: [
      (
        0,
        #"3ed5b7018678b400c87f470c9a85231b55c19d5076ce4856d1f2936ab9b9dc8a73b5b8da795c4734ce8e4ebe9435bc0358abb07994cd40f59455981197645f0b",
      ),
    ],
    incoming: [
      (
        0,
        #"35bbbdf06ed12d1dbd2390593a8bf1b00b20c9d90c19ecfe751381b282c1eec7dee21039f76c10e4bdefb3a1b963d77510f012c2e7949cd5c9298595d7d62d0c",
      ),
    ],
    outgoing: [
      (
        0,
        #"d9da310db3bbf063bde7d29b07f519e6b767b9176654e547fb22935ef5232f21dc9246b425979344fbc7bfdbd5543344c6d1f324a600e58cdc9d73d0edaac50d",
      ),
      (
        1,
        #"778543b64be748fd4f06c06259b25bc2d7647699c2bbfbda190b4f2bc37e41d1b38766d4b281c2827d3e521af9564fa24de1f45ca6cf51567225335ac4685d0a",
      ),
      (
        2,
        #"e8bbb48ee629e1953f22470dd75cb9e460ba5edb8f114ffa8bffaeec8ea8334bf649713bce5c50237c709e4f097f0842ef4ba398cccb2a782c94e1578860e50e",
      ),
    ],
  }

const opening_9: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 2,
    raw: #"7b2276223a224b45524931304a534f4e3030303136305f222c2274223a22726f74222c2264223a22454b4b3977525133725353317638614b58614e36516f2d47384f71435173366f4269704747394d2d344d4d70222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2232222c2270223a224549684f4f39524c6631415f736874344e676d36515a496d6c326259446f6b4138567866356e6f6646346966222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b5d2c226261223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    tally: 1,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"9673f3d8b9292dae4ac0c4f128b8187a3a6765c54f67fbf74433191e77cca657411ef0104f5a22339d76b52a63caeca22716f7bb62d51eb74249225547c71404",
      ),
    ],
    incoming: [
      (
        0,
        #"25f1987076355ebb3cf43c41abb4c4b67176b380f75524aaa601d0e971dd3c0b905016adfd49e4ede03f8970722dbd978aea296db6196da9a31ff6ec873b810c",
      ),
      (
        1,
        #"e14fb7d3305c97fcce79eb5f77fbc0e46b9092d137c08535efeb62c22e5261a45fd4702281fdfbab131f554b26ddfedbd70cd95f7feead548f989c2fec510509",
      ),
      (
        2,
        #"8576b23fa92c4fa32353935eafdce71da59640ad4b132f0731d6cdf4c3247a1767af3d1da027c2832ea416f3ea1af385ec922cd7cccf64fb78a4d167c3def700",
      ),
    ],
    outgoing: [
      (
        0,
        #"25f1987076355ebb3cf43c41abb4c4b67176b380f75524aaa601d0e971dd3c0b905016adfd49e4ede03f8970722dbd978aea296db6196da9a31ff6ec873b810c",
      ),
      (
        1,
        #"e14fb7d3305c97fcce79eb5f77fbc0e46b9092d137c08535efeb62c22e5261a45fd4702281fdfbab131f554b26ddfedbd70cd95f7feead548f989c2fec510509",
      ),
      (
        2,
        #"8576b23fa92c4fa32353935eafdce71da59640ad4b132f0731d6cdf4c3247a1767af3d1da027c2832ea416f3ea1af385ec922cd7cccf64fb78a4d167c3def700",
      ),
    ],
  }

const opening_10: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 2,
    raw: #"7b2276223a224b45524931304a534f4e3030303136305f222c2274223a22726f74222c2264223a22454b4b3977525133725353317638614b58614e36516f2d47384f71435173366f4269704747394d2d344d4d70222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2232222c2270223a224549684f4f39524c6631415f736874344e676d36515a496d6c326259446f6b4138567866356e6f6646346966222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c226272223a5b5d2c226261223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"f0f5899699126337a403095b8244f5b76436fe7fd7b27f661aa1f4bf22fe7983",
      #"bdbcc38b9f7b343f9e87922d1e25d57db16984965a1e38f1694fd866b7249085",
      #"d055afe5608e2b78498725527a62bf4c2338bea6e4f149a1b4e4b8032aec5e09",
    ],
    tally: 1,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"9673f3d8b9292dae4ac0c4f128b8187a3a6765c54f67fbf74433191e77cca657411ef0104f5a22339d76b52a63caeca22716f7bb62d51eb74249225547c71404",
      ),
    ],
    incoming: [
      (
        0,
        #"25f1987076355ebb3cf43c41abb4c4b67176b380f75524aaa601d0e971dd3c0b905016adfd49e4ede03f8970722dbd978aea296db6196da9a31ff6ec873b810c",
      ),
      (
        1,
        #"e14fb7d3305c97fcce79eb5f77fbc0e46b9092d137c08535efeb62c22e5261a45fd4702281fdfbab131f554b26ddfedbd70cd95f7feead548f989c2fec510509",
      ),
    ],
    outgoing: [
      (
        0,
        #"25f1987076355ebb3cf43c41abb4c4b67176b380f75524aaa601d0e971dd3c0b905016adfd49e4ede03f8970722dbd978aea296db6196da9a31ff6ec873b810c",
      ),
      (
        1,
        #"e14fb7d3305c97fcce79eb5f77fbc0e46b9092d137c08535efeb62c22e5261a45fd4702281fdfbab131f554b26ddfedbd70cd95f7feead548f989c2fec510509",
      ),
    ],
  }

const opening_11: WitnessEvent =
  WitnessEvent {
    aid: "EATZpxTur2pbBf9UcSP7bNNk4im58pmhXkz2XxtTAfGj",
    sn: 0,
    raw: #"7b2276223a224b45524931304a534f4e3030303231355f222c2274223a22696370222c2264223a224541545a70785475723270624266395563535037624e4e6b34696d3538706d68586b7a32587874544166476a222c2269223a224541545a70785475723270624266395563535037624e4e6b34696d3538706d68586b7a32587874544166476a222c2273223a2230222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2231222c2262223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c2263223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    tally: 1,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"328b24e91910b128566fd576eb9742f544a77248c35960c4c4c380db5186d740bea9f1b895c700efc41f116957f3dfae99dca377112de1de11d6e16181763002",
      ),
    ],
    incoming: [
      (
        0,
        #"0bd1dd97442fc1223d407a9028e529988abedcc545f2a8287de50d3cf66f3adf6516560b4b41af85348a68e882e7b6ac3cd4df6b18038650494bc936d881e20c",
      ),
    ],
    outgoing: [],
  }

const opening_12: WitnessEvent =
  WitnessEvent {
    aid: "EJvCkMtYHbMefUZVYAjNjI0tECyafsBA82noKVU5Bc4N",
    sn: 0,
    raw: #"7b2276223a224b45524931304a534f4e3030303132625f222c2274223a22696370222c2264223a22454a76436b4d745948624d6566555a5659416a4e6a493074454379616673424138326e6f4b5655354263344e222c2269223a22454a76436b4d745948624d6566555a5659416a4e6a493074454379616673424138326e6f4b5655354263344e222c2273223a2230222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2230222c2262223a5b5d2c2263223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [],
    tally: 0,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"e0fc8024a7a987bb6d746123f558617c49c07a2adbb0d765a525787943f5297c918b20e6a5591a830d858dd10b2c1c379b7850180ecf127136c6ca65ab4c9f0f",
      ),
    ],
    incoming: [],
    outgoing: [],
  }

const opening_13: WitnessEvent =
  WitnessEvent {
    aid: "ED52e3iUnexcTOVMuDwTzJPUQFbHwliOwqg6dmjk7Bvi",
    sn: 0,
    raw: #"7b2276223a224b45524931304a534f4e3030303231355f222c2274223a22696370222c2264223a2245443532653369556e657863544f564d754477547a4a505551466248776c694f77716736646d6a6b37427669222c2269223a2245443532653369556e657863544f564d754477547a4a505551466248776c694f77716736646d6a6b37427669222c2273223a2230222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2230222c2262223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c2263223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    tally: 0,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"f487eabd032772c5860745ad0b1405e914eba43c1ffd80a195bd247b13f8e6b0d3be407a11ffa0de33eb40e9cea12c225904a8908349893aec1895870c3b840b",
      ),
    ],
    incoming: [],
    outgoing: [],
  }

const opening_14: WitnessEvent =
  WitnessEvent {
    aid: "ED3mDZhcUd-2naRpF5IuaDMHcS6QoKXnrUyYZgYtPS8z",
    sn: 0,
    raw: #"7b2276223a224b45524931304a534f4e3030303231355f222c2274223a22696370222c2264223a224544336d445a686355642d326e6152704635497561444d48635336516f4b586e725579595a6759745053387a222c2269223a224544336d445a686355642d326e6152704635497561444d48635336516f4b586e725579595a6759745053387a222c2273223a2230222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2236222c2262223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c2263223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    tally: 6,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"57276f5919acaf57e4b2b7565210b94192bf24b774913e5025fbadf0b07ba34a9fd04148014a5cb26da698808fc5d81070fcededf485d3718fef2a34b09c5807",
      ),
    ],
    incoming: [
      (
        0,
        #"e4ddedda0390e71a82b1d089ab6fd34c6b872703c2ebf328f0e5ed6a5f1abf04f6fb027206e564ef63f304bce8a42afc1acd14f4e28a81814dbfd27a07bd5305",
      ),
      (
        1,
        #"428fdc562edd6f85ef9d78d9d5ff4fd3ed90d3b68ad54db9d3e9bbaccce56a64e1636e11b6c3300f618427e9787e781eb54af99b2aa897b150c65deb82fc7f0c",
      ),
      (
        2,
        #"2892fabff23708ed2a996165fb64fd4a5746a266a20640049eaa43cc44d74c0329931ebf16de89e3238e6fb43c5c534a9f4c23e26ab515e039a2e76045c9340b",
      ),
      (
        3,
        #"c68f7624e1166d22d80e397e18bb86228cd36bc9ad4cf3f24e3b1cb1cdee3f1f08d887b06222d46e1e8d65bf3b538ae38043b28ba40d7cc9ceff56eb01e8e506",
      ),
      (
        4,
        #"2c818e60e2bc08df3c2133def28de8d61ff3161815e578324543953261545b6c534e73fdb32daf485a218f4bddb397e6bbdb84d3ca936d67630afd8e9d499d0f",
      ),
    ],
    outgoing: [],
  }

const opening_15: WitnessEvent =
  WitnessEvent {
    aid: "EK2yEfOqPealBis14Qsz0SryEboxaAu9CG24ttSxUKW9",
    sn: 0,
    raw: #"7b2276223a224b45524931304a534f4e3030303231355f222c2274223a22696370222c2264223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2269223a22454b327945664f715065616c426973313451737a3053727945626f78614175394347323474745378554b5739222c2273223a2230222c226b74223a2231222c226b223a5b22444b4b706d4f77504d543046506131455f575743526137586d6b6364513476566d3853476e474b4d50316b48225d2c226e74223a2231222c226e223a5b2245507979756b39704f6837566f754c634b70594d357750766d343265634e7a654857324d7561717a476c4552225d2c226274223a2235222c2262223a5b2242454c6b4a56454e46634455595166377a6337635132716d36796f6674306b64684858334349387557774d68222c22424a427a632d70324c7a4932324d5a69543844313175384261506d31616138306f5259324c32794b4974636c222c22424b384a464e526f477576672d7843396976653350354f375357706e52786b2d694c6b6d706f4b57666f6f34222c22424c56565038536f4d7572347950725938613548326c6e7070694e524a785251794c63735042654f68635373222c22424e486f455059646c34312d374778422d726138653669667444424e635f524e6472556a3435475341795a4a225d2c2263223a5b5d2c2261223a5b5d7d",
    current: [
      #"a2a998ec0f313d053dad44fd658245aed79a471d438bd59bc4869c628c3f5907",
    ],
    next: [#"fcb2ba4f693a1ed5a2e2dc2a960ce703ef9b8d9e70dcde1d6d8cb9aab31a5111"],
    roster: [
      #"42e425510d15c0d46107fbcdcedc436aa6eb2a1fb7491d8475f7088f2e5b0321",
      #"907373ea762f3236d8c6624fc0f5d6ef0168f9b569af34a116362f6c8a22d725",
      #"af0914d4681aebe0fb10bd8af7b73f93bb496a6747193e88b926a682967e8a38",
      #"b5553fc4a832eaf8c8fad8f1ae47da59e9a62351271450c8b72c3c178e85c4ac",
      #"d1e810f61d978d7eec6c41fab6bc7ba89fb4304d73f44d76b523e39192032649",
    ],
    tally: 5,
    cuts: [],
    adds: [],
    controllers: [
      (
        0,
        #"5ac06bb3a6046342a6d8699a6003cca13dd9fd12b75853b0cef6516a0abf9a43d66afa85b3cdb6a2c9f22e4dd12fd80237bd47c0cc768ffb956af1d9b0ae5805",
      ),
    ],
    incoming: [
      (
        0,
        #"359d27f6333d6777d829b00fffd9a7174a04b247063e5feb9901c14b36f564ecdb48fb1d96e4baf471165df60c8bc3cc9f7dc38036eb66603b37c02fe953e10f",
      ),
    ],
    outgoing: [],
  }

test complete_replacement_advance() {
  witness_step(1, opening_0, opening_1)
}

test other_event_outgoing_advance() fail {
  witness_step(1, opening_0, opening_2)
}

test incoming_only_advance() fail {
  witness_step(1, opening_0, opening_3)
}

test outgoing_only_advance() fail {
  witness_step(1, opening_0, opening_4)
}

test duplicate_outgoing_advance() fail {
  witness_step(1, opening_0, opening_5)
}

test threshold_only_one_advance() fail {
  witness_step(1, opening_0, opening_6)
}

test threshold_only_four_advance() {
  witness_step(1, opening_0, opening_7)
}

test three_old_at_zero_advance() {
  witness_step(0, opening_0, opening_8)
}

test three_old_at_one_advance() fail {
  witness_step(1, opening_0, opening_8)
}

test second_with_three_advance() {
  witness_step(1, opening_1, opening_9)
}

test second_with_three_prefix() {
  witness_step(1, opening_0, opening_1) && witness_step(1, opening_1, opening_9)
}

test second_with_two_advance() fail {
  witness_step(1, opening_1, opening_10)
}

test second_with_two_prefix() fail {
  witness_step(1, opening_0, opening_1) && witness_step(
    1,
    opening_1,
    opening_10,
  )
}

test missing_prefix_advance() {
  witness_step(1, opening_3, opening_9)
}

test missing_prefix_prefix() fail {
  witness_step(1, opening_0, opening_3) && witness_step(1, opening_3, opening_9)
}

test enroll_tally_one() {
  witness_booking(opening_11)
}

test enroll_tally_size() {
  witness_booking(opening_0)
}

test enroll_zero_roster() fail {
  witness_booking(opening_12)
}

test enroll_zero_tally() fail {
  witness_booking(opening_13)
}

test enroll_oversized_tally() fail {
  witness_booking(opening_14)
}

test enroll_missing_receipts() fail {
  witness_booking(opening_15)
}
