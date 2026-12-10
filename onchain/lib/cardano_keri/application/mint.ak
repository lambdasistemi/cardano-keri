//// The mint of the application policy.
////
//// ## Responsibility
//// Decides a transaction's mint and burn under the application policy from
//// the actions its redeemer lists: each action is accepted by its own rule,
//// each asset an action brings into being is minted exactly once, no other
//// positive quantity is minted, and every burn is the approval of a request
//// the transaction spends from the application address. A booking also needs
//// the attestation of its inception in the mint field (`application/registration`).
////
//// ## Dependencies
//// `application/configuration`, `application/held`,
//// `application/registration`;
//// `singular_state/preimage`; the Aiken standard library.
////
//// ## Assumptions
//// The ledger runs the mint handler whenever the policy appears in the mint,
//// and runs the spend handler of every input at the application address.
////
//// ## Invariants
//// Everything minted under the policy is accounted for by an action of the
//// transaction, and everything burned is consumed from an input at the
//// application address, so the closed set of actions is the whole mint and
//// burn.

use aiken/collection/dict
use aiken/collection/list
use cardano/address.{Script}
use cardano/assets.{AssetName, PolicyId, quantity_of, tokens}
use cardano/transaction.{OutputReference, Transaction}
use cardano_keri/application/action.{
  Action, BookRegistration, BookTermination, CreateConfiguration,
}
use cardano_keri/application/configuration.{
  create_configuration, opened_registry,
}
use cardano_keri/application/registration.{
  book_registration, registration_approval, registration_at,
}
use cardano_keri/application/termination.{
  book_termination, termination_approval,
}
use singular_state/preimage.{configuration_token_name}

/// The asset an action brings into being, when it does.
fn birth(
  state_hash: PolicyId,
  application_policy: PolicyId,
  action: Action,
  tx: Transaction,
) -> Option<AssetName> {
  when action is {
    CreateConfiguration { seed, .. } ->
      Some(
        configuration_token_name(
          opened_registry(state_hash, application_policy, seed),
        ),
      )
    BookRegistration { output_index } ->
      when registration_at(tx.outputs, output_index) is {
        Some((_, data)) -> Some(registration_approval(data))
        None -> None
      }
    BookTermination { registry, key, .. } ->
      Some(termination_approval(registry, key))
  }
}

/// Model `creationsOf`: the creations of the registry a seed opens.
fn creations_of(actions: List<Action>, seed: OutputReference) -> Int {
  list.count(
    actions,
    fn(action) {
      when action is {
        CreateConfiguration { seed: created, .. } -> created == seed
        _ -> False
      }
    },
  )
}

/// Model `bookedOnce`: each booked output is booked once.
fn booked_once(actions: List<Action>) -> Bool {
  distinct(
    list.filter_map(
      actions,
      fn(action) {
        when action is {
          BookRegistration { output_index } -> Some(output_index)
          BookTermination { output_index, .. } -> Some(output_index)
          _ -> None
        }
      },
    ),
  )
}

fn distinct(items: List<Int>) -> Bool {
  when items is {
    [] -> True
    [first, ..rest] -> !list.has(rest, first) && distinct(rest)
  }
}

/// One action.
fn action_accepted(
  attestation_policy: PolicyId,
  initial_floor: Int,
  network_id: Int,
  state_hash: PolicyId,
  minimum_deposit: Int,
  checkpoint_minimum_ada: Int,
  termination_carrier: Int,
  application_policy: PolicyId,
  actions: List<Action>,
  tx: Transaction,
  action: Action,
) -> Bool {
  when action is {
    CreateConfiguration { seed, output_index } ->
      when list.at(tx.outputs, output_index) is {
        Some(output) -> and {
            creations_of(actions, seed) == 1,
            create_configuration(
              state_hash,
              application_policy,
              seed,
              output,
              tx,
            ),
          }
        None -> False
      }
    BookRegistration { output_index } ->
      book_registration(
        attestation_policy,
        initial_floor,
        network_id,
        application_policy,
        minimum_deposit,
        output_index,
        tx,
      )
    BookTermination { pending, output_index, registry, key } ->
      book_termination(
        application_policy,
        checkpoint_minimum_ada,
        termination_carrier,
        pending,
        output_index,
        registry,
        key,
        tx,
      )
  }
}

/// The quantity of `name` the application address's inputs hold.
fn consumed(
  application_policy: PolicyId,
  name: AssetName,
  tx: Transaction,
) -> Int {
  list.foldl(
    tx.inputs,
    0,
    fn(input, total) {
      if input.output.address.payment_credential == Script(application_policy) {
        total + quantity_of(input.output.value, application_policy, name)
      } else {
        total
      }
    },
  )
}

/// Model `mintClosed`: each asset an action brings into being is minted as
/// often as actions bring it into being; everything else minted under the policy
/// is burned, and burned from the application address.
fn accounted(
  application_policy: PolicyId,
  births: List<AssetName>,
  tx: Transaction,
) -> Bool {
  and {
    list.all(
      births,
      fn(name) {
        quantity_of(tx.mint, application_policy, name) == list.count(
          births,
          fn(born) { born == name },
        )
      },
    ),
    list.all(
      dict.to_pairs(tokens(tx.mint, application_policy)),
      fn(Pair(name, quantity)) {
        if quantity > 0 {
          list.has(births, name)
        } else {
          quantity == 0 - consumed(application_policy, name, tx)
        }
      },
    ),
  }
}

/// The accepted mint and burn under the application policy of a transaction.
pub fn application_mint(
  attestation_policy: PolicyId,
  initial_floor: Int,
  network_id: Int,
  state_hash: PolicyId,
  minimum_deposit: Int,
  checkpoint_minimum_ada: Int,
  termination_carrier: Int,
  application_policy: PolicyId,
  actions: List<Action>,
  tx: Transaction,
) -> Bool {
  and {
    booked_once(actions),
    list.all(
      actions,
      fn(action) {
        action_accepted(
          attestation_policy,
          initial_floor,
          network_id,
          state_hash,
          minimum_deposit,
          checkpoint_minimum_ada,
          termination_carrier,
          application_policy,
          actions,
          tx,
          action,
        )
      },
    ),
    accounted(
      application_policy,
      list.filter_map(
        actions,
        fn(action) { birth(state_hash, application_policy, action, tx) },
      ),
      tx,
    ),
  }
}
