//// The locator of a registry beside KERI's fold.
////
//// The locator is a token of the release's state script that records the seed
//// and the application of a registry. It is created with the registry and
//// never spent: the state script refuses any fold that also spends an input at
//// its address other than the state it folds.
////
//// The control is a complete valid fold of KERI's registration, judged by the
//// state script's own rule (`singular_state/fold.fold`, the function the
//// compiled spend handler runs): the registry's state before and after with the
//// roots of the real trie, the booked request with its approval, the holding,
//// the minted active token and the burned approval. The refused transaction is
//// that same fold plus the locator of KERI's registry among the inputs. The
//// application validator is not the guard: the locator sits at the state
//// script, not at the application address, so the application's handlers do
//// not run for it. The off-chain test runs the compiled script through the
//// ledger evaluator.

use aiken/collection/list
use aiken/merkle_patricia_forestry as mpf
use cardano/assets.{add, from_lovelace}
use cardano/transaction.{
  InlineDatum, Input, Output, OutputReference, Transaction,
}
use cardano_keri/application/action.{FoldRegistration}
use cardano_keri/application/configuration_vectors as cfg
use cardano_keri/testing/keri_application_requests.{
  Fold, fold, fold_tx, reference, registry, state_address,
}
use singular_state/fold.{Register, fold as state_fold, leaf_active}
use singular_state/preimage.{locator_token_name}
use singular_state/state.{LocatorDatum, StateDatum}

/// Where the registry's state sits, and where the locator does.
fn state_reference() -> OutputReference {
  reference(1)
}

fn locator_reference() -> OutputReference {
  reference(40)
}

fn state_output(root: ByteArray) -> Output {
  Output {
    address: state_address(),
    value: from_lovelace(2) |> add(registry().policy, registry().name, 1),
    datum: InlineDatum(StateDatum { root }),
    reference_script: None,
  }
}

/// The locator of KERI's registry, as the state script holds it.
fn locator_input() -> Input {
  Input {
    output_reference: locator_reference(),
    output: Output {
      address: state_address(),
      value: from_lovelace(2)
        |> add(registry().policy, locator_token_name(registry()), 1),
      datum: InlineDatum(
        LocatorDatum { seed: cfg.seed, application: cfg.application_policy },
      ),
      reference_script: None,
    },
  }
}

/// KERI's fold with the registry's state continuation: the state of the empty
/// trie before, the state of the trie that holds the key after, the holding
/// right after the state output.
fn keri_fold() -> Fold {
  let f = fold()
  let trie = mpf.insert(mpf.empty, f.data.key, leaf_active, [])
  Fold {
    ..f,
    inputs_before: [
      Input {
        output_reference: state_reference(),
        output: state_output(mpf.root(mpf.empty)),
      },
    ],
    before: [state_output(mpf.root(trie))],
    redeemer: FoldRegistration { holding_index: 1 },
  }
}

fn keri_changes() -> List<fold.Change> {
  let f = keri_fold()
  [
    Register {
      request: reference(60),
      key: f.data.key,
      holding: 1,
      deposit: f.data.deposit,
      proof: [],
    },
  ]
}

fn judged(tx: Transaction) -> Bool {
  state_fold(
    cfg.seed,
    cfg.application_policy,
    keri_changes(),
    state_reference(),
    tx,
  )
}

test the_state_script_accepts_the_keri_fold() {
  judged(fold_tx(keri_fold()))
}

test a_keri_fold_that_also_spends_the_locator_is_refused_by_the_state_script() {
  let tx = fold_tx(keri_fold())
  and {
    judged(tx),
    !judged(
      Transaction { ..tx, inputs: list.concat(tx.inputs, [locator_input()]) },
    ),
  }
}

test the_locator_is_refused_wherever_it_stands_among_the_inputs() {
  let tx = fold_tx(keri_fold())
  let inputs = tx.inputs
  and {
    judged(tx),
    list.all(
      [
        [locator_input(), ..inputs],
        list.concat(inputs, [locator_input()]),
        list.concat(
          list.take(inputs, 1),
          [locator_input(), ..list.drop(inputs, 1)],
        ),
      ],
      fn(all) { !judged(Transaction { ..tx, inputs: all }) },
    ),
  }
}
