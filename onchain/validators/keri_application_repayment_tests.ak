//// #757 — a return is paid only by outputs that name the request it repays.
////
//// The refund of a returned request is counted from the outputs to its refund
//// address whose inline datum is the repayment datum naming the request's
//// output reference: constructor 3 of the application's datum sum, holding
//// the reference. An output that names another input, names nothing, or
//// carries any other datum does not count, so one output cannot satisfy the
//// check of two inputs. The datum is spelled in `repayment_fixture`, never
//// produced by the code under test. The verdicts are the Lean's
//// (`Application.moneyRouted`, `paidToNaming`).

use aiken/builtin
use aiken/crypto.{blake2b_256}
use cardano/address.{Address}
use cardano/assets.{from_lovelace}
use cardano/transaction.{
  DatumHash, InlineDatum, Output, OutputReference, Spend, Transaction,
}
use cardano_keri/application/action.{Action, ReturnRegistration, SpendAction}
use cardano_keri/application/configuration_vectors as cfg
use cardano_keri/application/held
use cardano_keri/application/row_vectors as rows
use cardano_keri/testing/keri_application_requests.{
  Return, application, approval_of, mint_of, reference, request_input, return_tx,
  returned,
}
use cardano_keri/testing/repayment_fixture.{pays_naming, pays_plain, repays}
use keri_application

fn run_mint(actions: List<Action>, tx: Transaction) -> Bool {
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

fn run_spend(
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

fn accepts(tx: Transaction) -> Bool {
  keri_application_requests.accepts(run_mint, run_spend, tx)
}

fn refund_address() -> Address {
  rows.refund_address
}

fn spender() -> Address {
  rows.spender_address
}

/// The request the return spends and the checkpoint a conviction would spend.
fn request_ref() -> OutputReference {
  reference(60)
}

fn checkpoint_ref() -> OutputReference {
  OutputReference { transaction_id: #"0e0f1011", output_index: 3 }
}

/// The perfect return of the Lean row `return-at-deadline` with `outputs`
/// instead of its payouts: the request holds 18, the tip is 1.
fn returning(outputs: List<Output>) -> Transaction {
  Transaction { ..return_tx(returned()), outputs }
}

fn change() -> Output {
  pays_plain(spender(), 1)
}

test a_return_paid_by_an_output_naming_the_request_is_accepted() {
  accepts(
    returning([pays_naming(refund_address(), 17, request_ref()), change()]),
  )
}

test a_refund_split_over_outputs_naming_the_request_is_accepted() {
  accepts(
    returning(
      [
        pays_naming(refund_address(), 10, request_ref()),
        pays_naming(refund_address(), 7, request_ref()),
        change(),
      ],
    ),
  )
}

test a_refund_by_an_output_with_no_datum_is_refused() {
  !accepts(returning([pays_plain(refund_address(), 17), change()]))
}

test a_refund_by_an_output_naming_another_input_is_refused() {
  !accepts(
    returning([pays_naming(refund_address(), 17, checkpoint_ref()), change()]),
  )
}

test a_refund_half_of_which_names_nothing_is_refused() {
  !accepts(
    returning(
      [
        pays_naming(refund_address(), 10, request_ref()),
        pays_plain(refund_address(), 7),
        change(),
      ],
    ),
  )
}

test a_refund_half_of_which_names_another_input_is_refused() {
  !accepts(
    returning(
      [
        pays_naming(refund_address(), 10, request_ref()),
        pays_naming(refund_address(), 7, checkpoint_ref()),
        change(),
      ],
    ),
  )
}

test a_refund_one_lovelace_short_by_naming_outputs_is_refused() {
  !accepts(
    returning([pays_naming(refund_address(), 16, request_ref()), change()]),
  )
}

test a_naming_output_to_another_address_is_not_the_refund() {
  !accepts(returning([pays_naming(spender(), 17, request_ref()), change()]))
}

// ---- only the repayment datum names an input -----------------------------------------

fn with_datum(datum: transaction.Datum) -> Transaction {
  returning(
    [
      Output {
        address: refund_address(),
        value: from_lovelace(17),
        datum,
        reference_script: None,
      },
      change(),
    ],
  )
}

fn reference_data(ref: OutputReference) -> Data {
  builtin.constr_data(
    0,
    [builtin.b_data(ref.transaction_id), builtin.i_data(ref.output_index)],
  )
}

test the_repayment_datum_naming_the_request_is_the_one_accepted_form() {
  accepts(with_datum(InlineDatum(repays(request_ref()))))
}

test a_datum_hash_does_not_name_the_request() {
  !accepts(
    with_datum(
      DatumHash(blake2b_256(builtin.serialise_data(repays(request_ref())))),
    ),
  )
}

test the_reference_alone_does_not_name_the_request() {
  !accepts(with_datum(InlineDatum(reference_data(request_ref()))))
}

test the_reference_under_another_constructor_does_not_name_the_request() {
  !accepts(
    with_datum(
      InlineDatum(builtin.constr_data(2, [reference_data(request_ref())])),
    ),
  ) && !accepts(
    with_datum(
      InlineDatum(builtin.constr_data(0, [reference_data(request_ref())])),
    ),
  ) && !accepts(
    with_datum(
      InlineDatum(builtin.constr_data(1, [reference_data(request_ref())])),
    ),
  )
}

test the_repayment_datum_with_a_second_field_does_not_name_the_request() {
  let extra: Data = 0
  !accepts(
    with_datum(
      InlineDatum(
        builtin.constr_data(3, [reference_data(request_ref()), extra]),
      ),
    ),
  )
}

test the_repayment_datum_with_a_malformed_reference_does_not_name_the_request() {
  let short: Data = builtin.constr_data(
    0,
    [builtin.b_data(request_ref().transaction_id)],
  )
  !accepts(with_datum(InlineDatum(builtin.constr_data(3, [short]))))
}

/// A repayment datum is its own kind of datum: it is none of the application's
/// records, so an output carrying it is never read as a request or a
/// configuration record.
test a_repayment_datum_is_no_application_record() {
  let output = pays_naming(refund_address(), 17, request_ref())
  held.held_datum(output) == None
}

// ---- two returns to one address ------------------------------------------------------

/// Two requests refunding the same address are returned in one transaction:
/// the first holds 18 and owes 17, the second owes 15 more.
fn two_returns(outputs: List<Output>) -> Transaction {
  let first = returned()
  let other = rows.request_data(9003)
  let tx = return_tx(Return { ..first, lower: 20, upper: 25 })
  Transaction {
    ..tx,
    inputs: [
      request_input(0, first.data, first.request_lovelace),
      request_input(
        1,
        other,
        other.deposit + cfg.registration_cost + cfg.minimum_tip,
      ),
    ],
    outputs,
    mint: mint_of(
      [
        (application(), approval_of(first.data), -1),
        (application(), approval_of(other), -1),
      ],
    ),
    redeemers: [
      Pair(Spend(reference(60)), as_data(ReturnRegistration)),
      Pair(Spend(reference(61)), as_data(ReturnRegistration)),
      Pair(transaction.Mint(application()), as_data(no_actions())),
    ],
  }
}

fn as_data(value: Data) -> Data {
  value
}

fn no_actions() -> List<Action> {
  []
}

fn second_request_ref() -> OutputReference {
  reference(61)
}

/// What the second return owes: its request less the tip.
fn second_owed() -> Int {
  let other = rows.request_data(9003)
  other.deposit + cfg.registration_cost
}

test two_returns_to_one_address_each_paid_by_an_output_naming_it_are_accepted() {
  accepts(
    two_returns(
      [
        pays_naming(refund_address(), 17, request_ref()),
        pays_naming(refund_address(), second_owed(), second_request_ref()),
        change(),
      ],
    ),
  )
}

/// The sum of both refunds in one output naming the first request: the second
/// request's return is not paid, whatever the output holds.
test one_output_of_both_refunds_naming_one_request_pays_only_that_request() {
  !accepts(
    two_returns(
      [
        pays_naming(refund_address(), 17 + second_owed(), request_ref()),
        change(),
      ],
    ),
  ) && !accepts(
    two_returns(
      [
        pays_naming(refund_address(), 17 + second_owed(), second_request_ref()),
        change(),
      ],
    ),
  )
}

test one_output_of_both_refunds_with_no_datum_pays_neither_request() {
  !accepts(
    two_returns([pays_plain(refund_address(), 17 + second_owed()), change()]),
  )
}
