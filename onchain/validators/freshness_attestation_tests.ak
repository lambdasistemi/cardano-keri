//// The attestation minting policy (#731, slice 2): the REAL `freshness_attestation.freshness_attestation.mint` handler
//// on a full `Transaction`.
////
//// The accepted mints are the rows of `freshness_mint_vectors`, which the generator projects from the Lean oracle and the
//// real keripy replies; the expected token names are the generator's own (`name` of each row), never the library's. What
//// this file adds to the rows is the transaction around them: one unit of one name (D14), burning (D14), and the
//// execution budget of a twelve-witness mint (D15), printed by `aiken check` for the receipt.

use aiken/builtin
use aiken/collection/list
use cardano/assets.{PolicyId, Value, from_asset, merge}
use cardano/transaction.{Transaction, placeholder}
use cardano_keri/freshness_mint_vectors.{
  MintRow, application_policy, attestation_policy, burn_rows, input, range,
  row_budget_twelve_of_twelve, row_real_sn1_all_six, state_policy,
}
use freshness_attestation

fn transaction_of(r: MintRow, mint: Value) -> Transaction {
  Transaction {
    ..placeholder,
    reference_inputs: list.indexed_map(r.inputs, input),
    validity_range: range(r.upper, r.inclusive),
    mint,
  }
}

fn handler(r: MintRow, mint: Value) -> Bool {
  freshness_attestation.freshness_attestation.mint(
    state_policy,
    application_policy,
    r.redeemer,
    attestation_policy,
    transaction_of(r, mint),
  )
}

fn minted_name(r: MintRow) -> ByteArray {
  r.name
}

// --- minted-name-is-the-facts: one unit of one name -----------------------------------------------

test mints_one_unit_of_the_name_of_the_facts() {
  let r = row_real_sn1_all_six()
  handler(r, from_asset(attestation_policy, minted_name(r), 1))
}

test refuses_a_name_that_is_not_the_facts() {
  let r = row_real_sn1_all_six()
  let tampered = r.name |> bytearray_flip
  !handler(r, from_asset(attestation_policy, tampered, 1))
}

test refuses_two_units_of_the_name() {
  let r = row_real_sn1_all_six()
  !handler(r, from_asset(attestation_policy, minted_name(r), 2))
}

test refuses_a_second_name_beside_the_right_one() {
  let r = row_real_sn1_all_six()
  let second = other_name(r)
  !handler(
    r,
    merge(
      from_asset(attestation_policy, minted_name(r), 1),
      from_asset(attestation_policy, second, 1),
    ),
  )
}

test refuses_the_right_name_beside_a_burn_of_another() {
  let r = row_real_sn1_all_six()
  let second = other_name(r)
  !handler(
    r,
    merge(
      from_asset(attestation_policy, minted_name(r), 1),
      from_asset(attestation_policy, second, -1),
    ),
  )
}

test refuses_a_mint_that_names_no_token_of_this_policy() {
  let r = row_real_sn1_all_six()
  let other: PolicyId = #"0101010101010101010101010101010101010101010101010101010101"
  !handler(r, from_asset(other, minted_name(r), 1))
}

// --- burn-any-holder ---------------------------------------------------------------------------------

test burns_with_any_redeemer_and_no_reference_input() {
  let r = row_real_sn1_all_six()
  let tx = Transaction {
    ..placeholder,
    mint: from_asset(attestation_policy, minted_name(r), -1),
  }
  freshness_attestation.freshness_attestation.mint(
    state_policy,
    application_policy,
    42,
    attestation_policy,
    tx,
  )
}

test burns_several_names_at_once() {
  let r = row_real_sn1_all_six()
  let tx = Transaction {
    ..placeholder,
    mint: merge(
      from_asset(attestation_policy, minted_name(r), -3),
      from_asset(attestation_policy, other_name(r), -1),
    ),
  }
  freshness_attestation.freshness_attestation.mint(
    state_policy,
    application_policy,
    r.redeemer,
    attestation_policy,
    tx,
  )
}

test refuses_a_burn_with_a_positive_quantity_riding_along() fail {
  let r = row_real_sn1_all_six()
  let tx = Transaction {
    ..placeholder,
    mint: merge(
      from_asset(attestation_policy, minted_name(r), -1),
      from_asset(attestation_policy, other_name(r), 1),
    ),
  }
  freshness_attestation.freshness_attestation.mint(
    state_policy,
    application_policy,
    42,
    attestation_policy,
    tx,
  )
}

// --- the mint rows through the handler ---------------------------------------------------------------

// --- budget-fits (D15): twelve listed witnesses, twelve replies ---------------------------------------
// `aiken check` prints the memory and CPU of this test; the receipt records them against 14,000,000 / 10,000,000,000.

test budget_twelve_witnesses_twelve_replies() {
  let r = row_budget_twelve_of_twelve()
  handler(r, from_asset(attestation_policy, minted_name(r), 1))
}

// --- helpers -------------------------------------------------------------------------------------------

fn other_name(r: MintRow) -> ByteArray {
  r.name |> bytearray_flip
}

fn bytearray_flip(b: ByteArray) -> ByteArray {
  // change the first byte: another name of the same width
  let first = builtin.index_bytearray(b, 0)
  builtin.cons_bytearray(
    if first == 0 {
      1
    } else {
      0
    },
    builtin.slice_bytearray(1, builtin.length_of_bytearray(b) - 1, b),
  )
}

// --- every burn cell of the oracle: the script accepts a burn whatever the redeemer and the holder; the ledger judges
// that the burner holds the token (D14), which is why the Lean's `noToken` cells are accepted here ------------------

test every_burn_cell_of_the_oracle_is_accepted_by_the_script() {
  list.all(
    burn_rows(),
    fn(b) {
      freshness_attestation.freshness_attestation.mint(
        state_policy,
        application_policy,
        42,
        attestation_policy,
        Transaction {
          ..placeholder,
          mint: from_asset(attestation_policy, b.name, -1),
        },
      )
    },
  )
}

// --- the redeemer bytes the design page publishes (budget rows): measured here, so a drift fails ----------------------

fn redeemer_bytes(r: MintRow) -> Int {
  let data: Data = r.redeemer
  builtin.length_of_bytearray(builtin.serialise_data(data))
}

test the_redeemer_of_twelve_witnesses_and_twelve_replies_is_3701_bytes() {
  redeemer_bytes(row_budget_twelve_of_twelve()) == 3701
}

test the_redeemer_of_the_six_real_replies_is_2027_bytes() {
  redeemer_bytes(row_real_sn1_all_six()) == 2027
}
