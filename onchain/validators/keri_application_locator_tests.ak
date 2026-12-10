//// The locator of a registry beside KERI's fold.
////
//// The locator is a token of the release's state script that records the seed
//// and the application of a registry. It is created with the registry and
//// never spent: the state script refuses any fold that also spends an input at
//// its address other than the state it folds. These tests run that guard of
//// the pinned Singular release, `fold_spends_only_state`, over the inputs of
//// KERI's own fold transaction, with the locator of KERI's registry added.
////
//// The application validator is not the guard: the locator sits at the state
//// script, not at the application address, so the application's handlers do
//// not run for it. The refusal is the state script's, and the transaction the
//// builder submits is judged by it (the off-chain test runs the compiled
//// script through the ledger evaluator).

use aiken/collection/list
use cardano/assets.{add, from_lovelace}
use cardano/transaction.{InlineDatum, Input, Output, OutputReference}
use cardano_keri/application/configuration_vectors as cfg
use cardano_keri/testing/keri_application_requests.{
  Fold, fold, fold_tx, reference, registry, state_address, state_input,
}
use singular_state/fold.{fold_spends_only_state}
use singular_state/preimage.{locator_token_name}
use singular_state/state.{LocatorDatum}

fn locator_reference() -> OutputReference {
  reference(40)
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

fn keri_fold_inputs() -> List<Input> {
  fold_tx(Fold { ..fold(), inputs_before: [state_input(1)] }).inputs
}

test a_keri_fold_spends_only_the_state() {
  fold_spends_only_state(registry().policy, reference(1), keri_fold_inputs())
}

test a_keri_fold_that_also_spends_the_locator_is_refused_by_the_state_script() {
  and {
    fold_spends_only_state(registry().policy, reference(1), keri_fold_inputs()),
    !fold_spends_only_state(
      registry().policy,
      reference(1),
      list.concat(keri_fold_inputs(), [locator_input()]),
    ),
  }
}

test the_locator_is_refused_wherever_it_stands_among_the_inputs() {
  let inputs = keri_fold_inputs()
  list.all(
    [
      [locator_input(), ..inputs],
      list.concat(inputs, [locator_input()]),
      list.concat(
        list.take(inputs, 1),
        [locator_input(), ..list.drop(inputs, 1)],
      ),
    ],
    fn(all) { !fold_spends_only_state(registry().policy, reference(1), all) },
  )
}
